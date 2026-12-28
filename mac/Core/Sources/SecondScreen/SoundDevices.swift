import AudioToolbox
import Core
import CoreAudio
import Foundation

/// The microphones and speakers that macOS uses.
package enum SoundDevices {
    static var input: AudioDeviceID? {
        get { device(kAudioHardwarePropertyDefaultInputDevice) }
        set {
            guard var newValue else { return }
            var place = address(kAudioHardwarePropertyDefaultInputDevice)
            let size = UInt32(MemoryLayout<AudioDeviceID>.size)
            AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &place, 0, nil, size, &newValue)
        }
    }

    static var output: AudioDeviceID? { device(kAudioHardwarePropertyDefaultOutputDevice) }

    static func find(uid: String) -> AudioDeviceID? {
        var place = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var name = uid as CFString
        var found = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let result = withUnsafeMutablePointer(to: &name) { name in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &place, UInt32(MemoryLayout<CFString>.size), name,
                &size, &found
            )
        }
        return result == noErr && found != kAudioObjectUnknown ? found : nil
    }

    /// It plays to this device from now on, or records from it, whatever the person uses otherwise.
    package static func tie(_ queue: AudioQueueRef, to uid: String) -> OSStatus {
        var name = uid as CFString
        return withUnsafeMutablePointer(to: &name) { name in
            let size = UInt32(MemoryLayout<CFString>.size)
            return AudioQueueSetProperty(queue, kAudioQueueProperty_CurrentDevice, name, size)
        }
    }

    static func uid(of device: AudioDeviceID) -> String? {
        var place = address(kAudioDevicePropertyDeviceUID)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &place, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    /// Nil for speakers that cannot be silent, such as many screens.
    static func isMute(_ device: AudioDeviceID) -> Bool? {
        var place = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var isMute = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        let result = AudioObjectGetPropertyData(device, &place, 0, nil, &size, &isMute)
        return result == noErr ? isMute != 0 : nil
    }

    static func mute(_ device: AudioDeviceID, _ isMute: Bool) {
        var place = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var value = UInt32(isMute ? 1 : 0)
        AudioObjectSetPropertyData(device, &place, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    private static func device(_ which: AudioObjectPropertySelector) -> AudioDeviceID? {
        var place = address(which)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let system = AudioObjectID(kAudioObjectSystemObject)
        let result = AudioObjectGetPropertyData(system, &place, 0, nil, &size, &device)
        return result == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func address(
        _ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}

/// The Mac's own speaker, silent while the phone plays the sound, and as it was afterwards.
final class OwnSpeaker: Sendable {
    private static let key = "speakerSilencedForPhone"
    private let silenced = Locked<AudioDeviceID?>(nil)

    func silence() {
        guard let device = SoundDevices.output, SoundDevices.isMute(device) == false else { return }
        SoundDevices.mute(device, true)
        silenced.with { $0 = device }
        UserDefaults.standard.set(SoundDevices.uid(of: device), forKey: Self.key)
    }

    func giveBack() {
        guard let device = silenced.with({ device in defer { device = nil }; return device }) else { return }
        SoundDevices.mute(device, false)
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    /// Call when the app starts, in case it ended before it could give the speaker back.
    static func giveBackAfterCrash() {
        guard let uid = UserDefaults.standard.string(forKey: key) else { return }
        if let device = SoundDevices.find(uid: uid) { SoundDevices.mute(device, false) }
        UserDefaults.standard.removeObject(forKey: key)
    }
}
