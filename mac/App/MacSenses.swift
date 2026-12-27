import AppModel
import AVFoundation
import Core
import CoreGraphics
import Foundation
import IOKit
import IOKit.ps

/// What this Mac can tell about who is near it. Only the photo needs a permission.
final class RealMacSenses: MacSenses {
    private let camera = MacCamera()
    private let isPhoneInside: () -> Bool
    private var awake: (any NSObjectProtocol)?
    private var wrongPasswords: Int?

    init(isPhoneInside: @escaping () -> Bool) { self.isPhoneInside = isPhoneInside }

    func sample() -> GuardSample {
        let any = CGEventType(rawValue: ~0)
        let idle = any.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) } ?? .infinity
        // Nobody can have typed one if nobody has touched anything.
        if wrongPasswords == nil || idle < 15 { wrongPasswords = LockScreen.wrongPasswords }
        return GuardSample(
            isLocked: LockScreen.isLocked, idle: idle, hasPower: hasPower, isLidOpen: isLidOpen,
            wrongPasswords: wrongPasswords, isPhoneInside: isPhoneInside(),
            // Only how many, to tell a typed password from a finger.
            keys: Int(CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown))
        )
    }

    var mayPhotograph: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }

    func askForCamera() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }

    func photo() async throws -> Data { try await camera.photo() }

    func stayAwake(_ isKept: Bool) {
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        // Also keeps macOS from slowing us down while the display is dark.
        awake = isKept ? ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Watching while it is locked"
        ) : nil
    }

    private var hasPower: Bool {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(info).takeUnretainedValue() as String == kIOPMACPowerKey
    }

    /// Always open on a Mac without a lid.
    private var isLidOpen: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(root) }
        let closed = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return !(closed?.takeRetainedValue() as? Bool ?? false)
    }
}
