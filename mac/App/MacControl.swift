import AppKit
import AppModel
import AudioToolbox
import CoreAudio
import IOKit.pwr_mgt
import os

/// The real screen lock, volume and sleep of this Mac. None of it needs a permission.
final class RealMacControls: MacControls {
    private let logger = Logger(subsystem: "Bringback", category: "remote")
    private var assertion: IOPMAssertionID?

    var volume: Int? {
        get {
            guard let device = speakers, var place = volumePlace(on: device) else { return nil }
            var level = Float32(0)
            var size = UInt32(MemoryLayout<Float32>.size)
            let result = AudioObjectGetPropertyData(device, &place, 0, nil, &size, &level)
            return result == noErr ? Int((level * 100).rounded()) : nil
        }
        set {
            guard let newValue, let device = speakers, var place = volumePlace(on: device) else { return }
            var level = Float32(newValue) / 100
            let size = UInt32(MemoryLayout<Float32>.size)
            AudioObjectSetPropertyData(device, &place, 0, nil, size, &level)
            // Whoever turns it up wants to hear something.
            var mute = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
            var isMute = UInt32(newValue == 0 ? 1 : 0)
            if AudioObjectHasProperty(device, &mute) {
                AudioObjectSetPropertyData(device, &mute, 0, nil, UInt32(MemoryLayout<UInt32>.size), &isMute)
            }
        }
    }

    /// The screen may still go dark. The Mac itself stays reachable.
    var isKeptAwake: Bool {
        get { assertion != nil }
        set {
            guard newValue != isKeptAwake else { return }
            if let assertion {
                IOPMAssertionRelease(assertion)
                self.assertion = nil
            } else {
                var new = IOPMAssertionID(0)
                let result = IOPMAssertionCreateWithName(
                    kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                    "Kept awake from the phone" as CFString, &new
                )
                if result == kIOReturnSuccess { assertion = new }
            }
        }
    }

    var isLocked: Bool { LockScreen.isLocked }

    /// There is no public way to do this. If the usual one ever goes away, turning off the display
    /// locks as well, unless the person has set a delay for the password.
    func lock() {
        let login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/A/login", RTLD_NOW)
        if let login, let found = dlsym(login, "SACLockScreenImmediate") {
            typealias Lock = @convention(c) () -> Int32
            if unsafeBitCast(found, to: Lock.self)() == 0 { return }
        }
        logger.error("Could not lock the screen directly, so the display is turned off")
        let turnOff = Process()
        turnOff.executableURL = URL(filePath: "/usr/bin/pmset")
        turnOff.arguments = ["displaysleepnow"]
        try? turnOff.run()
    }

    private var speakers: AudioDeviceID? {
        var place = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let system = AudioObjectID(kAudioObjectSystemObject)
        let result = AudioObjectGetPropertyData(system, &place, 0, nil, &size, &device)
        return result == noErr && device != 0 ? device : nil
    }

    /// Nil for speakers without a volume of their own, such as many screens.
    private func volumePlace(on device: AudioDeviceID) -> AudioObjectPropertyAddress? {
        var place = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        var canSet = DarwinBoolean(false)
        guard AudioObjectHasProperty(device, &place),
              AudioObjectIsPropertySettable(device, &place, &canSet) == noErr, canSet.boolValue
        else { return nil }
        return place
    }

    private func address(
        _ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
