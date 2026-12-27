import AppKit
import AppModel
import Carbon.HIToolbox

/// The real clipboard.
struct MacClipboard: Clipboard {
    private static let secret = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    var changes: Int { NSPasteboard.general.changeCount }

    func read() -> String? { NSPasteboard.general.string(forType: .string) }

    func write(_ text: String, isSecret: Bool) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        if isSecret { board.setString("", forType: Self.secret) }
    }

    func clear() { NSPasteboard.general.clearContents() }
}

/// Control, Option and C, in every app. This old way of macOS is the one that needs no permission.
@MainActor
final class SendShortcut {
    static let name = "⌃⌥C"
    private static var action: () -> Void = {}
    private var key: EventHotKeyRef?

    init(_ action: @escaping () -> Void) {
        Self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { SendShortcut.action() }
            return noErr
        }, 1, &pressed, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x4252_424B), id: 1)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_C), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &key
        )
    }
}
