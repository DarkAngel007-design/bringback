import AppKit
import AppModel
import Core
import CoreGraphics
import IOKit.pwr_mgt
import OpenDirectory

/// The lock screen of this Mac: whether it is there, typing into it, and how often somebody got it wrong.
@MainActor
enum LockScreen {
    static var isLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// Lights up a dark display, as a touched key would.
    static func wake() {
        var activity = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("Used from the phone" as CFString, kIOPMUserActiveLocal, &activity)
    }

    /// Types and presses return. It looks before every letter, because a password must never end up in
    /// a window behind the lock screen. False if the Mac was or became unlocked.
    static func type(_ password: String) async -> Bool {
        guard isLocked else { return false }
        wake()
        try? await Task.sleep(for: .milliseconds(700))
        // Since macOS 26 the field appears only with the first key, which is then lost. An arrow types nothing.
        press(ControlInput.Key.right.code)
        try? await Task.sleep(for: .milliseconds(900))
        for letter in password {
            guard isLocked else { return false }
            press(0, typing: String(letter))
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard isLocked else { return false }
        press(ControlInput.Key.return.code)
        return true
    }

    /// macOS counts wrong passwords by itself, and starts again after a right one. Nil if it does not say.
    static var wrongPasswords: Int? {
        let attribute = "dsAttrTypeNative:accountPolicyData"
        guard let node = try? ODNode(session: .default(), type: ODNodeType(kODNodeTypeLocalNodes)),
              let user = try? node.record(
                  withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: [attribute]
              ),
              let data = try? user.values(forAttribute: attribute).first as? Data,
              let policy = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return policy["failedLoginCount"] as? Int
    }

    private static func press(_ code: CGKeyCode, typing text: String? = nil) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown)
            if let text {
                let units = Array(text.utf16)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            event?.post(tap: .cghidEventTap)
        }
    }
}

final class RealMacLock: MacLock {
    private let controls = RealMacControls()
    var isLocked: Bool { LockScreen.isLocked }
    var wrongPasswords: Int? { LockScreen.wrongPasswords }
    func type(_ password: String) async -> Bool { await LockScreen.type(password) }
    func lock() { controls.lock() }
}
