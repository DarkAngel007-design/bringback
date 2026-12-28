import AppKit
import AppModel
import AudioToolbox
import Core
import CoreAudio
import IOKit.ps
import IOKit.pwr_mgt
import os

/// The real screen lock, volume, music keys and sleep of this Mac. Only the keys need a permission.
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
            isMuted = newValue == 0
        }
    }

    var isMuted: Bool? {
        get {
            guard let device = speakers, var place = mutePlace(on: device) else { return nil }
            var isMuted = UInt32(0)
            var size = UInt32(MemoryLayout<UInt32>.size)
            let result = AudioObjectGetPropertyData(device, &place, 0, nil, &size, &isMuted)
            return result == noErr ? isMuted != 0 : nil
        }
        set {
            guard let newValue, let device = speakers, var place = mutePlace(on: device) else { return }
            var isMuted = UInt32(newValue ? 1 : 0)
            AudioObjectSetPropertyData(device, &place, 0, nil, UInt32(MemoryLayout<UInt32>.size), &isMuted)
        }
    }

    var battery: RemoteStatus.Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            // A mouse or a backup battery has a level too.
            guard let about = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  about[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let level = about[kIOPSCurrentCapacityKey] as? Int, let most = about[kIOPSMaxCapacityKey] as? Int,
                  most > 0
            else { continue }
            return .init(level: level * 100 / most, isCharging: about[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return nil
    }

    var mayPress: Bool { AXIsProcessTrusted() }

    func press(_ key: MediaKey) { MacKeyboard.press(key) }

    /// Whether this also locks the Mac is up to its settings, as when it goes dark by itself.
    func turnDisplayOff() {
        let turnOff = Process()
        turnOff.executableURL = URL(filePath: "/usr/bin/pmset")
        turnOff.arguments = ["displaysleepnow"]
        do {
            try turnOff.run()
        } catch {
            logger.error("Could not turn the display off: \(error)")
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
        turnDisplayOff()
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

    /// Nil for speakers that cannot be muted.
    private func mutePlace(on device: AudioDeviceID) -> AudioObjectPropertyAddress? {
        var place = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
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
