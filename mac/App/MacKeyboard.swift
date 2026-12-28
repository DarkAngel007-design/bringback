import AppKit
import Carbon.HIToolbox
import Core

/// Which key of this Mac's keyboard is which.
@MainActor
enum MacKeyboard {
    /// The key with this letter. It is not at the same place on every keyboard, such as Z on a German one.
    static func code(for letter: Character) -> CGKeyCode? {
        guard let wanted = letter.lowercased().utf16.first,
              let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            return (0..<128).first { code in
                var dead: UInt32 = 0
                var length = 0
                var units = [UniChar](repeating: 0, count: 4)
                UCKeyTranslate(
                    layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &units
                )
                return length == 1 && units[0] == wanted
            }
        }
    }

    /// Not keys like the others, but the ones with triangles on them.
    static func press(_ key: MediaKey) {
        let code = switch key {
        case .play: 16
        case .next: 17
        case .previous: 18
        }
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: code << 16 | state << 8, data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

extension ControlInput.Held {
    var code: CGKeyCode {
        switch self {
        case .command: 55
        case .shift: 56
        case .option: 58
        case .control: 59
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .command: .maskCommand
        case .shift: .maskShift
        case .option: .maskAlternate
        case .control: .maskControl
        }
    }
}

extension ControlInput.Key {
    /// Where these are on every Mac keyboard.
    private static let codes: [ControlInput.Key: CGKeyCode] = [
        .return: 36, .tab: 48, .space: 49, .delete: 51, .escape: 53, .home: 115, .pageUp: 116, .forwardDelete: 117,
        .end: 119, .pageDown: 121, .left: 123, .right: 124, .down: 125, .up: 126,
        .f1: 122, .f2: 120, .f3: 99, .f4: 118, .f5: 96, .f6: 97, .f7: 98, .f8: 100, .f9: 101, .f10: 109, .f11: 103,
        .f12: 111
    ]

    var code: CGKeyCode { Self.codes[self] ?? 0 }

    /// macOS counts arrows and all keys above and next to the letters as function keys, and shortcuts want to see it.
    var flags: CGEventFlags {
        [.return, .tab, .space, .delete, .escape].contains(self) ? [] : .maskSecondaryFn
    }
}
