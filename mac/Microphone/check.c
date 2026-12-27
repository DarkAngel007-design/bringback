// Asks the driver everything that macOS asks, and sends sound through it, without installing it.
// `build.sh --check` builds and runs this. It must never crash, because in macOS it would take the sound with it.

#include <CoreAudio/AudioServerPlugIn.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define MUST(what) do { if (!(what)) { printf("line %d: %s\n", __LINE__, #what); exit(1); } } while (0)

static AudioServerPlugInDriverRef driver;

static UInt32 Ask(AudioObjectID object, AudioObjectPropertySelector what, AudioObjectPropertyScope scope, void *to,
                  UInt32 room) {
    AudioObjectPropertyAddress a = { what, scope, kAudioObjectPropertyElementMain };
    UInt32 size = 0, given = 0;
    MUST((*driver)->HasProperty(driver, object, 0, &a));
    MUST((*driver)->GetPropertyDataSize(driver, object, 0, &a, 0, NULL, &size) == noErr);
    MUST(size <= room);
    if (size == 0) return 0;
    MUST((*driver)->GetPropertyData(driver, object, 0, &a, 0, NULL, size, &given, to) == noErr);
    MUST(given == size);
    // Too little room is an error or a shorter list, and nothing is written behind it.
    unsigned char small[8];
    memset(small, 0xAB, sizeof(small));
    (*driver)->GetPropertyData(driver, object, 0, &a, 0, NULL, 1, &given, small);
    for (int i = 1; i < 8; i++) MUST(small[i] == 0xAB);
    return size;
}

static void AskEverything(AudioObjectID object, const AudioObjectPropertySelector *all, int count) {
    unsigned char answer[1024];
    const AudioObjectPropertyScope scopes[] = {
        kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput
    };
    for (int i = 0; i < count; i++) for (int s = 0; s < 3; s++) Ask(object, all[i], scopes[s], answer, sizeof(answer));
    // What it does not know is refused, also for an object that is not there.
    AudioObjectPropertyAddress odd = { 'nope', kAudioObjectPropertyScopeGlobal, 0 };
    UInt32 size = 0;
    MUST(!(*driver)->HasProperty(driver, object, 0, &odd));
    MUST((*driver)->GetPropertyDataSize(driver, 99, 0, &odd, 0, NULL, &size) != noErr);
}

static void Move(UInt32 operation, AudioObjectID stream, Float64 at, Float32 *sound, UInt32 frames) {
    AudioServerPlugInIOCycleInfo info = { 0 };
    info.mInputTime.mSampleTime = info.mOutputTime.mSampleTime = at;
    MUST((*driver)->DoIOOperation(driver, 2, stream, 1, operation, frames, &info, sound, NULL) == noErr);
}

int main(int count, char **arguments) {
    void *file = dlopen(arguments[1], RTLD_NOW);
    MUST(file);
    void *(*create)(CFAllocatorRef, CFUUIDRef) = dlsym(file, "BringbackMicrophone_Create");
    MUST(create);
    MUST(create(NULL, IUnknownUUID) == NULL);
    IUnknownVTbl **found = create(NULL, kAudioServerPlugInTypeUUID);
    MUST(found);
    MUST((*found)->QueryInterface(found, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID),
                                  (LPVOID *)&driver) == S_OK);
    LPVOID none = NULL;
    MUST((*found)->QueryInterface(found, CFUUIDGetUUIDBytes(kAudioServerPlugInTypeUUID), &none) != S_OK && !none);
    // It never calls the host, so an empty one will do.
    AudioServerPlugInHostInterface nobody = { 0 };
    MUST((*driver)->Initialize(driver, &nobody) == noErr);

    const AudioObjectPropertySelector plugIn[] = {
        kAudioObjectPropertyBaseClass, kAudioObjectPropertyClass, kAudioObjectPropertyOwner,
        kAudioObjectPropertyManufacturer, kAudioObjectPropertyOwnedObjects, kAudioPlugInPropertyDeviceList,
        kAudioPlugInPropertyBoxList, kAudioPlugInPropertyTranslateUIDToDevice, kAudioPlugInPropertyResourceBundle
    };
    const AudioObjectPropertySelector device[] = {
        kAudioObjectPropertyBaseClass, kAudioObjectPropertyClass, kAudioObjectPropertyOwner, kAudioObjectPropertyName,
        kAudioObjectPropertyManufacturer, kAudioObjectPropertyOwnedObjects, kAudioDevicePropertyDeviceUID,
        kAudioDevicePropertyModelUID, kAudioDevicePropertyTransportType, kAudioDevicePropertyRelatedDevices,
        kAudioDevicePropertyClockDomain, kAudioDevicePropertyDeviceIsAlive, kAudioDevicePropertyDeviceIsRunning,
        kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioDevicePropertyDeviceCanBeDefaultSystemDevice,
        kAudioDevicePropertyLatency, kAudioDevicePropertyStreams, kAudioObjectPropertyControlList,
        kAudioDevicePropertySafetyOffset, kAudioDevicePropertyNominalSampleRate,
        kAudioDevicePropertyAvailableNominalSampleRates, kAudioDevicePropertyIsHidden,
        kAudioDevicePropertyPreferredChannelsForStereo, kAudioDevicePropertyPreferredChannelLayout,
        kAudioDevicePropertyZeroTimeStampPeriod
    };
    const AudioObjectPropertySelector stream[] = {
        kAudioObjectPropertyBaseClass, kAudioObjectPropertyClass, kAudioObjectPropertyOwner,
        kAudioObjectPropertyOwnedObjects, kAudioStreamPropertyIsActive, kAudioStreamPropertyDirection,
        kAudioStreamPropertyTerminalType, kAudioStreamPropertyStartingChannel, kAudioStreamPropertyLatency,
        kAudioStreamPropertyVirtualFormat, kAudioStreamPropertyPhysicalFormat,
        kAudioStreamPropertyAvailableVirtualFormats, kAudioStreamPropertyAvailablePhysicalFormats
    };
    AskEverything(1, plugIn, sizeof(plugIn) / 4);
    AskEverything(2, device, sizeof(device) / 4);
    AskEverything(3, stream, sizeof(stream) / 4);
    AskEverything(4, stream, sizeof(stream) / 4);

    // A microphone in the list of microphones, and not in the list of speakers.
    UInt32 may = 9;
    Ask(2, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeInput, &may, 4);
    MUST(may == 1);
    Ask(2, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput, &may, 4);
    MUST(may == 0);

    // The one format is taken, and any other one refused.
    AudioObjectPropertyAddress format = { kAudioStreamPropertyVirtualFormat, kAudioObjectPropertyScopeGlobal, 0 };
    AudioStreamBasicDescription only;
    Ask(3, format.mSelector, format.mScope, &only, sizeof(only));
    MUST((*driver)->SetPropertyData(driver, 3, 0, &format, 0, NULL, sizeof(only), &only) == noErr);
    only.mSampleRate = 44100;
    MUST((*driver)->SetPropertyData(driver, 3, 0, &format, 0, NULL, sizeof(only), &only) != noErr);

    // What is written for a time is read at that time, also where the ring begins again.
    enum { FRAMES = 512 };
    Float32 out[FRAMES], in[FRAMES];
    MUST((*driver)->StartIO(driver, 2, 1) == noErr && (*driver)->StartIO(driver, 2, 2) == noErr);
    for (int piece = 0; piece < 400; piece++) {
        for (int i = 0; i < FRAMES; i++) out[i] = sinf((piece * FRAMES + i) * 0.05f);
        Move(kAudioServerPlugInIOOperationWriteMix, 4, piece * FRAMES, out, FRAMES);
        if (piece < 3) continue;
        Move(kAudioServerPlugInIOOperationReadInput, 3, (piece - 3) * FRAMES + 7, in, FRAMES);
        for (int i = 0; i < FRAMES; i++) MUST(in[i] == sinf(((piece - 3) * FRAMES + 7 + i) * 0.05f));
    }
    // Later than anything that was written, or so old that it is gone: silence, and no echo.
    Move(kAudioServerPlugInIOOperationReadInput, 3, 400 * FRAMES, in, FRAMES);
    for (int i = 0; i < FRAMES; i++) MUST(in[i] == 0);
    Move(kAudioServerPlugInIOOperationReadInput, 3, 0, in, FRAMES);
    for (int i = 0; i < FRAMES; i++) MUST(in[i] == 0);
    Move(kAudioServerPlugInIOOperationReadInput, 3, -600, in, FRAMES);

    // Its clock goes on with the right speed.
    Float64 sample = 0, first = 0;
    UInt64 host = 0, firstHost = 0, seed = 0;
    for (int i = 0; i < 100; i++) {
        usleep(10000);
        MUST((*driver)->GetZeroTimeStamp(driver, 2, 1, &sample, &host, &seed) == noErr);
        if (i == 0) { first = sample; firstHost = host; }
    }
    MUST(sample - first >= 32768);
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    double seconds = (double)(host - firstHost) * base.numer / base.denom / 1e9;
    MUST(fabs((sample - first) / seconds - 48000) < 1);

    // Once everybody has stopped, the next one starts with silence.
    MUST((*driver)->StopIO(driver, 2, 1) == noErr && (*driver)->StopIO(driver, 2, 2) == noErr);
    UInt32 isRunning = 9;
    Ask(2, kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal, &isRunning, 4);
    MUST(isRunning == 0);
    MUST((*driver)->StartIO(driver, 2, 1) == noErr);
    Move(kAudioServerPlugInIOOperationReadInput, 3, 399 * FRAMES, in, FRAMES);
    for (int i = 0; i < FRAMES; i++) MUST(in[i] == 0);
    MUST((*driver)->StopIO(driver, 2, 1) == noErr);
    printf("The driver answers everything, and sound goes through\n");
    return 0;
}
