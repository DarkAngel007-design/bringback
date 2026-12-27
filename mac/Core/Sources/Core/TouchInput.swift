import Foundation

/// What the mouse and the keyboard do on the mirrored phone. See `protocol/schemas/touch.input.schema.json`.
public enum TouchInput: Equatable, Sendable {
    /// Shares of the phone's screen, from its top left corner.
    public struct Place: Equatable, Sendable {
        public let across: Double
        public let down: Double

        /// Nothing can be next to the screen.
        public init(across: Double, down: Double) {
            self.across = min(max(across, 0), 1)
            self.down = min(max(down, 0), 1)
        }
    }

    public enum Key: String, Sendable {
        case `return`, delete, left, right, up, down, tab // swiftlint:disable:this identifier_name
    }

    public enum Edit: String, Sendable {
        case copy, paste, cut
        case selectAll = "select_all"
    }

    case press(Place), move(Place), release(Place)
    case back, home, recents
    case text(String)
    case key(Key)
    case edit(Edit)

    var body: [String: Any] {
        switch self {
        case .press(let place): Self.body("down", place)
        case .move(let place): Self.body("move", place)
        case .release(let place): Self.body("up", place)
        case .back: ["do": "back"]
        case .home: ["do": "home"]
        case .recents: ["do": "recents"]
        case .text(let text): ["do": "text", "text": text]
        case .key(let key): ["do": "key", "key": key.rawValue]
        case .edit(let edit): ["do": "edit", "edit": edit.rawValue]
        }
    }

    /// Four digits are more than any phone has pixels.
    private static func body(_ action: String, _ place: Place) -> [String: Any] {
        ["do": action, "x": (place.across * 10_000).rounded() / 10_000, "y": (place.down * 10_000).rounded() / 10_000]
    }
}
