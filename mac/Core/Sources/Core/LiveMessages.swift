import Foundation

/// Something the person slides from the phone to the Mac.
public struct Drag: Equatable, Sendable {
    public let id: String
    public let name: String
    public let count: Int
    /// A small JPEG, straight from the phone. Treat it like any other picture from outside.
    public let preview: Data?

    public init(id: String, name: String, count: Int, preview: Data?) {
        self.id = id
        self.name = name
        self.count = count
        self.preview = preview
    }
}

/// How full the phone is. See `protocol/schemas/phone.battery.schema.json`.
public struct PhoneBattery: Equatable, Sendable {
    /// In percent, from 0 to 100.
    public let level: Int
    public let isCharging: Bool

    public init(level: Int, isCharging: Bool) {
        self.level = level
        self.isCharging = isCharging
    }
}

/// What a finger on the phone does on this Mac. See `protocol/schemas/control.input.schema.json`.
public enum ControlInput: Equatable, Sendable {
    public enum Key: String, Sendable {
        case `return`, delete, escape, tab, left, right, up, down // swiftlint:disable:this identifier_name
        case space, home, end
        case forwardDelete = "forward_delete"
        case pageUp = "page_up"
        case pageDown = "page_down"
        case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12 // swiftlint:disable:this identifier_name
        case playPause = "play_pause"
    }

    /// Keys that are held while something else is pressed.
    public enum Held: String, CaseIterable, Sendable {
        case command, option, control, shift
    }

    /// What macOS does for several fingers on its own trackpad.
    public enum Gesture: String, Sendable {
        case missionControl = "mission_control"
        case appWindows = "app_windows"
        case nextSpace = "next_space"
        case previousSpace = "previous_space"
        case showDesktop = "show_desktop"
        case apps
        case zoomIn = "zoom_in"
        case zoomOut = "zoom_out"
    }

    /// In points, as the person sees them.
    case move(across: Double, down: Double)
    /// Shares of the main display, from its top left corner.
    case place(across: Double, down: Double)
    case scroll(across: Double, down: Double)
    case click, rightClick
    /// To drag something along.
    case press, release
    case text(String)
    case key(Key)
    case gesture(Gesture)
    /// A click, text or a key, while these are held.
    indirect case holding(Set<Held>, ControlInput)
}

/// What the phone says on its open line. See `protocol/schemas/phone.ready.schema.json` and `drag.*`.
public enum LiveMessage: Equatable, Sendable {
    /// The phone takes files at this port now.
    case ready(port: Int)
    case dragStarted(Drag)
    /// `across` goes from the left edge of the phone to the right, and `out` from the phone to the Mac.
    case dragMoved(id: String, across: Double, out: Double)
    case dragEnded(id: String, dropped: Bool)
    /// The person has unpaired on the phone.
    case unpaired
    /// Its person wants this Mac to use this phone. It says nothing new about the one that is in use.
    case take
    /// How to find the phone from anywhere: its key in iroh.
    case anywhere(String)
    /// Only after `LivePhone.askForBattery`.
    case battery(PhoneBattery)
    /// For the pointer or the keyboard. It counts only with the token of an open control.
    case input(token: String, ControlInput)

    /// Previews make a message long. Nothing longer than this is read.
    static let longest = 131_072

    /// Refuses anything the schemas refuse.
    init?(json: Data) {
        guard let object = MessageText.object(json),
              Set(object.keys) == ["v", "type", "id", "body"],
              object["v"] as? Int == 1,
              let id = object["id"] as? String, FileOffer.isID(id, prefix: "msg_"),
              let type = object["type"] as? String,
              let body = object["body"] as? [String: Any],
              let message = Self.read(type, Body(fields: body))
        else { return nil }
        self = message
    }

    private static func read(_ type: String, _ body: Body) -> LiveMessage? {
        switch type {
        case "phone.ready":
            guard body.has(["port"]), let port = body.whole("port", in: 1...65535) else { return nil }
            return .ready(port: port)
        case "drag.start":
            guard body.has(["drag_id", "name", "count"], maybe: ["preview"]),
                  let id = body.dragID, let count = body.whole("count", in: 1...100),
                  let name = body.fields["name"] as? String, FileOffer.isSafe(name: name)
            else { return nil }
            var preview: Data?
            if let text = body.fields["preview"] {
                guard let text = text as? String, (4...90_000).contains(text.utf8.count),
                      let data = Data(base64Encoded: text),
                      // Only what our phone makes. macOS reads many older kinds too, and those had holes.
                      data.starts(with: [0xFF, 0xD8, 0xFF])
                else { return nil }
                preview = data
            }
            return .dragStarted(Drag(id: id, name: FileOffer.clean(name), count: count, preview: preview))
        case "drag.move":
            guard body.has(["drag_id", "across", "out"]),
                  let id = body.dragID, let across = body.share("across"), let out = body.share("out")
            else { return nil }
            return .dragMoved(id: id, across: across, out: out)
        case "drag.end":
            guard body.has(["drag_id", "dropped"]), let id = body.dragID, let dropped = body.answer("dropped") else {
                return nil
            }
            return .dragEnded(id: id, dropped: dropped)
        case "pair.end":
            return body.has([]) ? .unpaired : nil
        case "phone.take":
            return body.has([]) ? .take : nil
        case "anywhere.hello":
            guard body.has(["id"]), let id = body.fields["id"] as? String, Fingerprint(hex: id) != nil else {
                return nil
            }
            return .anywhere(id)
        case "phone.battery":
            guard body.has(["level", "charging"]), let level = body.whole("level", in: 0...100),
                  let isCharging = body.answer("charging")
            else { return nil }
            return .battery(PhoneBattery(level: level, isCharging: isCharging))
        case "control.input":
            return body.input
        default:
            return nil
        }
    }

    // MARK: What the Mac says

    static func turn(isActive: Bool) -> String { write("phone.turn", ["state": isActive ? "active" : "waiting"]) }

    static func anywhereReply(id: String?) -> String {
        write("anywhere.reply", id.map { ["state": "on", "id": $0] } ?? ["state": "off"])
    }

    static func write(_ type: String, _ body: [String: Any], job: String? = nil) -> String {
        var message: [String: Any] = [
            "v": 1, "type": type, "id": "msg_" + UUID().uuidString.lowercased(), "body": body
        ]
        message["job_id"] = job
        let json = try? JSONSerialization.data(withJSONObject: message)
        return json.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
    }

    private struct Body {
        let fields: [String: Any]

        func has(_ needed: Set<String>, maybe: Set<String> = []) -> Bool {
            Set(fields.keys).subtracting(maybe) == needed
        }

        var dragID: String? {
            (fields["drag_id"] as? String).flatMap { FileOffer.isID($0, prefix: "drag_") ? $0 : nil }
        }

        // JSON numbers and booleans turn into each other in Foundation, so look at what was written.
        private func number(_ key: String) -> Double? {
            guard let number = fields[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return number.doubleValue
        }

        func whole(_ key: String, in range: ClosedRange<Int>) -> Int? {
            number(key).flatMap(Int.init(exactly:)).flatMap { range.contains($0) ? $0 : nil }
        }

        func share(_ key: String) -> Double? {
            number(key).flatMap { (0...1).contains($0) ? $0 : nil }
        }

        /// Everything else is refused, and so is anything that does not belong to what it does.
        var input: LiveMessage? {
            guard let token = fields["token"] as? String, Fingerprint(hex: token) != nil,
                  let action = fields["do"] as? String
            else { return nil }
            guard fields["with"] == nil else {
                guard ["click", "text", "key"].contains(action), let names = fields["with"] as? [String],
                      !names.isEmpty, Set(names).count == names.count,
                      case let held = names.compactMap(ControlInput.Held.init), held.count == names.count
                else { return nil }
                let rest = Body(fields: fields.filter { $0.key != "with" })
                guard case .input(_, let input) = rest.input else { return nil }
                return .input(token: token, .holding(Set(held), input))
            }
            let input: ControlInput? = switch (action, Set(fields.keys).subtracting(["token", "do"])) {
            case ("move", ["x", "y"]): pair(in: -10_000...10_000).map(ControlInput.move)
            case ("at", ["x", "y"]): pair(in: 0...1).map(ControlInput.place)
            case ("scroll", ["x", "y"]): pair(in: -10_000...10_000).map(ControlInput.scroll)
            case ("click", []): .click
            case ("right_click", []): .rightClick
            case ("down", []): .press
            case ("up", []): .release
            case ("text", ["text"]):
                (fields["text"] as? String).flatMap { (1...500).contains($0.unicodeScalars.count) ? .text($0) : nil }
            case ("key", ["key"]): (fields["key"] as? String).flatMap(ControlInput.Key.init).map(ControlInput.key)
            case ("gesture", ["gesture"]):
                (fields["gesture"] as? String).flatMap(ControlInput.Gesture.init).map(ControlInput.gesture)
            default: nil
            }
            return input.map { .input(token: token, $0) }
        }

        private func pair(in range: ClosedRange<Double>) -> (Double, Double)? {
            guard let across = number("x"), let down = number("y"), range.contains(across), range.contains(down)
            else { return nil }
            return (across, down)
        }

        func answer(_ key: String) -> Bool? {
            guard let value = fields[key] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
            return value.boolValue
        }
    }
}
