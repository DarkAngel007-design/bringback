// A microphone that is not there. What the app plays into it, every other app hears from it.
//
// macOS lets a microphone be added only by a driver like this one. It runs in a process of its own that macOS
// guards, without access to files or the network. It has one device with one channel, and one ring of sound: the
// app writes at a point in time, and readers get what was written for that time, or silence. See decision 069.

#include <CoreAudio/AudioServerPlugIn.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>

enum { kPlugIn = kAudioObjectPlugInObject, kDevice = 2, kInput = 3, kOutput = 4 };

#define DEVICE_UID "io.github.darkangel007-design.bringback.microphone"
#define DEVICE_NAME "Bringback Microphone"
#define MAKER "Bringback"
#define RATE 48000.0
// Longer than any app waits before it reads. A power of two.
#define RING 65536u
// How often macOS asks for the time, in samples.
#define PERIOD 16384u

static AudioServerPlugInHostRef gHost;
static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic UInt32 gReferences;
static UInt32 gRunning;
static UInt64 gStart, gPeriods;
static Float64 gTicksPerSample;
static Boolean gInputOn = true, gOutputOn = true;

static Float32 gRing[RING];
// The first sample that nobody has written yet.
static _Atomic UInt64 gWritten;

// MARK: What macOS asks for before anything else

static HRESULT Query(void *driver, REFIID id, LPVOID *out);
static ULONG Retain(void *driver) { return atomic_fetch_add(&gReferences, 1) + 1; }
static ULONG Release(void *driver) { return atomic_fetch_sub(&gReferences, 1) - 1; }

static OSStatus Initialize(AudioServerPlugInDriverRef driver, AudioServerPlugInHostRef host) {
    gHost = host;
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    gTicksPerSample = 1e9 / RATE * base.denom / base.numer;
    return noErr;
}

static OSStatus CreateDevice(AudioServerPlugInDriverRef d, CFDictionaryRef a, const AudioServerPlugInClientInfo *c,
                             AudioObjectID *o) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus DestroyDevice(AudioServerPlugInDriverRef d, AudioObjectID o) {
    return kAudioHardwareUnsupportedOperationError;
}
static OSStatus Client(AudioServerPlugInDriverRef d, AudioObjectID o, const AudioServerPlugInClientInfo *c) {
    return o == kDevice ? noErr : kAudioHardwareBadObjectError;
}
static OSStatus Change(AudioServerPlugInDriverRef d, AudioObjectID o, UInt64 action, void *info) {
    return o == kDevice ? noErr : kAudioHardwareBadObjectError;
}

// MARK: Properties

static AudioStreamBasicDescription Format(void) {
    return (AudioStreamBasicDescription) {
        .mSampleRate = RATE, .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = 4, .mFramesPerPacket = 1, .mBytesPerFrame = 4, .mChannelsPerFrame = 1, .mBitsPerChannel = 32
    };
}

// Gives back one value of any type.
#define GIVE(type, value) do { \
    *size = sizeof(type); \
    if (data) { if (room < sizeof(type)) return kAudioHardwareBadPropertySizeError; *(type *)data = (value); } \
    return noErr; } while (0)

// Gives back as many of these numbers as there is room for.
#define GIVE_LIST(type, ...) do { \
    const type list[] = { __VA_ARGS__ }; \
    UInt32 count = sizeof(list) / sizeof(type); \
    if (data && room / sizeof(type) < count) count = room / sizeof(type); \
    *size = count * (UInt32)sizeof(type); \
    if (data) memcpy(data, list, *size); \
    return noErr; } while (0)

#define GIVE_NOTHING do { *size = 0; return noErr; } while (0)
#define TEXT(text) (CFStringCreateCopy(NULL, CFSTR(text)))

static OSStatus GetPlugIn(const AudioObjectPropertyAddress *a, UInt32 with, const void *extra, UInt32 room,
                          UInt32 *size, void *data) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: GIVE(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: GIVE(AudioClassID, kAudioPlugInClassID);
    case kAudioObjectPropertyOwner: GIVE(AudioObjectID, kAudioObjectUnknown);
    case kAudioObjectPropertyManufacturer: GIVE(CFStringRef, TEXT(MAKER));
    case kAudioObjectPropertyOwnedObjects:
    case kAudioPlugInPropertyDeviceList: GIVE_LIST(AudioObjectID, kDevice);
    case kAudioPlugInPropertyBoxList:
    case kAudioPlugInPropertyClockDeviceList: GIVE_NOTHING;
    case kAudioPlugInPropertyResourceBundle: GIVE(CFStringRef, TEXT(""));
    case kAudioPlugInPropertyTranslateUIDToDevice: {
        Boolean isOurs = with == sizeof(CFStringRef) && extra && *(CFStringRef *)extra
            && CFStringCompare(*(CFStringRef *)extra, CFSTR(DEVICE_UID), 0) == kCFCompareEqualTo;
        GIVE(AudioObjectID, isOurs ? kDevice : kAudioObjectUnknown);
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus GetDevice(const AudioObjectPropertyAddress *a, UInt32 room, UInt32 *size, void *data) {
    Boolean isInput = a->mScope == kAudioObjectPropertyScopeInput, isOutput = a->mScope == kAudioObjectPropertyScopeOutput;
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: GIVE(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: GIVE(AudioClassID, kAudioDeviceClassID);
    case kAudioObjectPropertyOwner: GIVE(AudioObjectID, kPlugIn);
    case kAudioObjectPropertyName: GIVE(CFStringRef, TEXT(DEVICE_NAME));
    case kAudioObjectPropertyManufacturer: GIVE(CFStringRef, TEXT(MAKER));
    case kAudioDevicePropertyDeviceUID: GIVE(CFStringRef, TEXT(DEVICE_UID));
    case kAudioDevicePropertyModelUID: GIVE(CFStringRef, TEXT(DEVICE_UID ".model"));
    case kAudioDevicePropertyTransportType: GIVE(UInt32, kAudioDeviceTransportTypeVirtual);
    case kAudioDevicePropertyRelatedDevices: GIVE_LIST(AudioObjectID, kDevice);
    case kAudioDevicePropertyClockDomain: GIVE(UInt32, 0);
    case kAudioDevicePropertyDeviceIsAlive: GIVE(UInt32, 1);
    case kAudioDevicePropertyDeviceIsRunning: {
        pthread_mutex_lock(&gLock);
        UInt32 isRunning = gRunning > 0;
        pthread_mutex_unlock(&gLock);
        GIVE(UInt32, isRunning);
    }
    // It is a microphone, and nobody should pick it as a speaker. Only the app plays into it, by its name.
    case kAudioDevicePropertyDeviceCanBeDefaultDevice: GIVE(UInt32, isInput);
    case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: GIVE(UInt32, 0);
    case kAudioDevicePropertyLatency: GIVE(UInt32, 0);
    case kAudioDevicePropertySafetyOffset: GIVE(UInt32, 0);
    case kAudioDevicePropertyIsHidden: GIVE(UInt32, 0);
    case kAudioDevicePropertyZeroTimeStampPeriod: GIVE(UInt32, PERIOD);
    case kAudioDevicePropertyNominalSampleRate: GIVE(Float64, RATE);
    case kAudioDevicePropertyAvailableNominalSampleRates: GIVE_LIST(AudioValueRange, { RATE, RATE });
    case kAudioDevicePropertyPreferredChannelsForStereo: GIVE_LIST(UInt32, 1, 1);
    case kAudioObjectPropertyControlList: GIVE_NOTHING;
    case kAudioObjectPropertyOwnedObjects:
    case kAudioDevicePropertyStreams:
        if (isInput) GIVE_LIST(AudioObjectID, kInput);
        if (isOutput) GIVE_LIST(AudioObjectID, kOutput);
        GIVE_LIST(AudioObjectID, kInput, kOutput);
    case kAudioDevicePropertyPreferredChannelLayout: {
        AudioChannelLayout layout = {
            .mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions, .mNumberChannelDescriptions = 1,
            .mChannelDescriptions = { { .mChannelLabel = kAudioChannelLabel_Mono } }
        };
        GIVE(AudioChannelLayout, layout);
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus GetStream(AudioObjectID stream, const AudioObjectPropertyAddress *a, UInt32 room, UInt32 *size,
                          void *data) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: GIVE(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: GIVE(AudioClassID, kAudioStreamClassID);
    case kAudioObjectPropertyOwner: GIVE(AudioObjectID, kDevice);
    case kAudioObjectPropertyOwnedObjects: GIVE_NOTHING;
    case kAudioStreamPropertyIsActive: {
        pthread_mutex_lock(&gLock);
        UInt32 isOn = stream == kInput ? gInputOn : gOutputOn;
        pthread_mutex_unlock(&gLock);
        GIVE(UInt32, isOn);
    }
    case kAudioStreamPropertyDirection: GIVE(UInt32, stream == kInput ? 1 : 0);
    case kAudioStreamPropertyTerminalType:
        GIVE(UInt32, stream == kInput ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine);
    case kAudioStreamPropertyStartingChannel: GIVE(UInt32, 1);
    case kAudioStreamPropertyLatency: GIVE(UInt32, 0);
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat: GIVE(AudioStreamBasicDescription, Format());
    case kAudioStreamPropertyAvailableVirtualFormats:
    case kAudioStreamPropertyAvailablePhysicalFormats: {
        AudioStreamRangedDescription only = { .mFormat = Format(), .mSampleRateRange = { RATE, RATE } };
        GIVE(AudioStreamRangedDescription, only);
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

// Everything about a property goes through here. Without `data`, it only says how large the answer is.
static OSStatus Get(AudioObjectID object, const AudioObjectPropertyAddress *a, UInt32 with, const void *extra,
                    UInt32 room, UInt32 *size, void *data) {
    switch (object) {
    case kPlugIn: return GetPlugIn(a, with, extra, room, size, data);
    case kDevice: return GetDevice(a, room, size, data);
    case kInput:
    case kOutput: return GetStream(object, a, room, size, data);
    }
    return kAudioHardwareBadObjectError;
}

static Boolean IsSettable(AudioObjectID object, const AudioObjectPropertyAddress *a) {
    switch (a->mSelector) {
    case kAudioDevicePropertyNominalSampleRate: return object == kDevice;
    case kAudioStreamPropertyIsActive:
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat: return object == kInput || object == kOutput;
    }
    return false;
}

static OSStatus GetPropertySize(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p,
                                const AudioObjectPropertyAddress *a, UInt32 with, const void *extra, UInt32 *size) {
    if (!a || !size) return kAudioHardwareIllegalOperationError;
    return Get(o, a, with, extra, 0, size, NULL);
}

static OSStatus GetProperty(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p,
                            const AudioObjectPropertyAddress *a, UInt32 with, const void *extra, UInt32 room,
                            UInt32 *size, void *data) {
    if (!a || !size || !data) return kAudioHardwareIllegalOperationError;
    return Get(o, a, with, extra, room, size, data);
}

static Boolean HasProperty(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p,
                           const AudioObjectPropertyAddress *a) {
    UInt32 size = 0;
    // The size of this one depends on what is asked, so it is not asked for here.
    return a && Get(o, a, 0, NULL, 0, &size, NULL) == noErr;
}

static OSStatus IsPropertySettable(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p,
                                   const AudioObjectPropertyAddress *a, Boolean *isSettable) {
    if (!a || !isSettable) return kAudioHardwareIllegalOperationError;
    if (!HasProperty(d, o, p, a)) return kAudioHardwareUnknownPropertyError;
    *isSettable = IsSettable(o, a);
    return noErr;
}

// There is one format only, so all that can be set is what it is already, and whether a stream is on.
static OSStatus SetProperty(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p,
                            const AudioObjectPropertyAddress *a, UInt32 with, const void *extra, UInt32 size,
                            const void *data) {
    if (!a || !data) return kAudioHardwareIllegalOperationError;
    if (!IsSettable(o, a)) return kAudioHardwareUnsupportedOperationError;
    switch (a->mSelector) {
    case kAudioDevicePropertyNominalSampleRate:
        if (size != sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
        return *(const Float64 *)data == RATE ? noErr : kAudioHardwareIllegalOperationError;
    case kAudioStreamPropertyIsActive:
        if (size != sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
        pthread_mutex_lock(&gLock);
        *(o == kInput ? &gInputOn : &gOutputOn) = *(const UInt32 *)data != 0;
        pthread_mutex_unlock(&gLock);
        return noErr;
    default: {
        if (size != sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
        const AudioStreamBasicDescription *wish = data, only = Format();
        Boolean isSame = wish->mFormatID == only.mFormatID && wish->mSampleRate == only.mSampleRate
            && wish->mChannelsPerFrame == only.mChannelsPerFrame && wish->mBitsPerChannel == only.mBitsPerChannel;
        return isSame ? noErr : kAudioDeviceUnsupportedFormatError;
    }
    }
}

// MARK: Sound

static OSStatus StartIO(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client) {
    if (o != kDevice) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gLock);
    if (gRunning++ == 0) {
        // Time begins again, so nothing that was said before may come back.
        memset(gRing, 0, sizeof(gRing));
        atomic_store(&gWritten, 0);
        gPeriods = 0;
        gStart = mach_absolute_time();
    }
    pthread_mutex_unlock(&gLock);
    return noErr;
}

static OSStatus StopIO(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client) {
    if (o != kDevice) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gLock);
    if (gRunning > 0) gRunning--;
    pthread_mutex_unlock(&gLock);
    return noErr;
}

static OSStatus GetZeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client, Float64 *sample,
                                 UInt64 *host, UInt64 *seed) {
    if (o != kDevice) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gLock);
    Float64 ticks = gTicksPerSample * PERIOD;
    if (mach_absolute_time() >= gStart + (UInt64)((gPeriods + 1) * ticks)) gPeriods++;
    *sample = (Float64)(gPeriods * PERIOD);
    *host = gStart + (UInt64)(gPeriods * ticks);
    *seed = 1;
    pthread_mutex_unlock(&gLock);
    return noErr;
}

static OSStatus WillDo(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client, UInt32 operation, Boolean *will,
                       Boolean *isInPlace) {
    if (o != kDevice) return kAudioHardwareBadObjectError;
    if (will) *will = operation == kAudioServerPlugInIOOperationReadInput
        || operation == kAudioServerPlugInIOOperationWriteMix;
    if (isInPlace) *isInPlace = true;
    return noErr;
}

static OSStatus Begin(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client, UInt32 operation, UInt32 frames,
                      const AudioServerPlugInIOCycleInfo *info) {
    return o == kDevice ? noErr : kAudioHardwareBadObjectError;
}

static void Write(const Float32 *from, UInt64 at, UInt32 frames) {
    for (UInt32 i = 0; i < frames; i++) gRing[(at + i) & (RING - 1)] = from[i];
    atomic_store_explicit(&gWritten, at + frames, memory_order_release);
}

static void Read(Float32 *to, UInt64 at, UInt32 frames) {
    UInt64 end = atomic_load_explicit(&gWritten, memory_order_acquire);
    UInt64 begin = end > RING ? end - RING : 0;
    for (UInt32 i = 0; i < frames; i++) {
        UInt64 time = at + i;
        to[i] = time >= begin && time < end ? gRing[time & (RING - 1)] : 0;
    }
}

static OSStatus DoIO(AudioServerPlugInDriverRef d, AudioObjectID o, AudioObjectID stream, UInt32 client,
                     UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *info, void *main,
                     void *second) {
    if (o != kDevice) return kAudioHardwareBadObjectError;
    if (!main || !info || frames > RING) return kAudioHardwareIllegalOperationError;
    if (operation == kAudioServerPlugInIOOperationWriteMix && stream == kOutput) {
        if (info->mOutputTime.mSampleTime >= 0) Write(main, (UInt64)info->mOutputTime.mSampleTime, frames);
    } else if (operation == kAudioServerPlugInIOOperationReadInput && stream == kInput) {
        if (info->mInputTime.mSampleTime >= 0) Read(main, (UInt64)info->mInputTime.mSampleTime, frames);
        else memset(main, 0, frames * sizeof(Float32));
    }
    return noErr;
}

// MARK: How macOS finds all of this

static AudioServerPlugInDriverInterface gInterface = {
    NULL, Query, Retain, Release, Initialize, CreateDevice, DestroyDevice, Client, Client, Change, Change,
    HasProperty, IsPropertySettable, GetPropertySize, GetProperty, SetProperty, StartIO, StopIO, GetZeroTimeStamp,
    WillDo, Begin, DoIO, Begin
};
static AudioServerPlugInDriverInterface *gInterfacePointer = &gInterface;
static AudioServerPlugInDriverRef gDriver = &gInterfacePointer;

static HRESULT Query(void *driver, REFIID id, LPVOID *out) {
    if (!out) return kAudioHardwareIllegalOperationError;
    CFUUIDRef wanted = CFUUIDCreateFromUUIDBytes(NULL, id);
    Boolean isOurs = CFEqual(wanted, IUnknownUUID) || CFEqual(wanted, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(wanted);
    *out = isOurs ? gDriver : NULL;
    if (!isOurs) return E_NOINTERFACE;
    Retain(driver);
    return S_OK;
}

__attribute__((visibility("default"))) void *BringbackMicrophone_Create(CFAllocatorRef allocator, CFUUIDRef type) {
    if (!CFEqual(type, kAudioServerPlugInTypeUUID)) return NULL;
    Retain(gDriver);
    return gDriver;
}
