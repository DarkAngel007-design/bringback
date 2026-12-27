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
    /// How to find the phone from anywhere: its key in iroh.
    case anywhere(String)

    /// Previews make a message long. Nothing longer than this is read.
    static let longest = 131_072

    /// Refuses anything the schemas refuse.
    init?(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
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
                      let data = Data(base64Encoded: text)
                else { return nil }
                preview = data
            }
            return .dragStarted(Drag(id: id, name: name, count: count, preview: preview))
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
        case "anywhere.hello":
            guard body.has(["id"]), let id = body.fields["id"] as? String, Fingerprint(hex: id) != nil else {
                return nil
            }
            return .anywhere(id)
        default:
            return nil
        }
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

        func answer(_ key: String) -> Bool? {
            guard let value = fields[key] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
            return value.boolValue
        }
    }
}
