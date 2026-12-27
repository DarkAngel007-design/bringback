import AppKit
import AppModel
import Core
import CoreGraphics
import IOKit.pwr_mgt
import OpenDirectory

/// The lock screen of this Mac: whether it is there, typing into it, and how often somebody got it wrong.
@MainActor
enum LockScreen {
    /// How many letters the last password had. A wrong one stays in the field.
    private static var leftBehind = 0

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
        for key in LockKey.keys(for: password, leftBehind: leftBehind) {
            guard isLocked else { return false }
            press(key)
            // The field needs a moment to appear.
            try? await Task.sleep(for: .milliseconds(key == .arrow ? 900 : 25))
        }
        leftBehind = password.count
        return true
    }

    private static func press(_ key: LockKey) {
        switch key {
        case .arrow: press(ControlInput.Key.right.code)
        case .selectAll: press(MacKeyboard.code(for: "a") ?? 0, holding: .maskCommand)
        case .delete: press(ControlInput.Key.delete.code)
        case .letter(let letter): press(0, typing: String(letter))
        case .enter: press(ControlInput.Key.return.code)
        }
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

    private static func press(_ code: CGKeyCode, typing text: String? = nil, holding flags: CGEventFlags = []) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown)
            // Set also if there are none, so that a key held at the Mac does not turn a letter into a command.
            event?.flags = flags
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
