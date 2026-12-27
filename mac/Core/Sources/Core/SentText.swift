import Foundation

/// Text that goes from one device to the other's clipboard. See `protocol/schemas/text.send.schema.json`.
public struct SentText: Equatable, Sendable {
    /// Longer text travels as a file.
    public static let longest = 10_000
    /// What a message can take at most, when every character is written in its longest form.
    static let longestMessage = 131_072

    public let text: String
    /// Only ever true for a web link. The other device then opens it as well.
    public let opens: Bool

    /// Nil if it is empty or too long. A link opens only if `opens` is asked for.
    public init?(_ text: String, opens: Bool = false) {
        guard (1...Self.longest).contains(text.unicodeScalars.count) else { return nil }
        self.text = text
        self.opens = opens && Self.link(text) != nil
    }

    /// Refuses anything the schema refuses.
    init?(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              Set(object.keys) == ["v", "type", "id", "body"],
              object["v"] as? Int == 1, object["type"] as? String == "text.send",
              let id = object["id"] as? String, FileOffer.isID(id, prefix: "msg_"),
              let body = object["body"] as? [String: Any], Set(body.keys) == ["text", "open"],
              let text = body["text"] as? String,
              let open = body["open"] as? NSNumber, CFGetTypeID(open) == CFBooleanGetTypeID(),
              let sent = SentText(text, opens: open.boolValue), sent.opens == open.boolValue
        else { return nil }
        self = sent
    }

    func message() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "v": 1, "type": "text.send", "id": "msg_" + UUID().uuidString.lowercased(),
            "body": ["text": text, "open": opens]
        ])
    }

    /// The link, if the text is one web link and nothing else. Other kinds could start other apps.
    public var link: URL? { Self.link(text) }

    private static func link(_ text: String) -> URL? {
        guard text.count <= 2048, !text.contains(where: \.isWhitespace),
              let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host()?.isEmpty == false
        else { return nil }
        return url
    }

    /// Whether it looks like a code to sign in with, such as 482 913 or G-482913.
    public var isCode: Bool {
        let tight = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { $0 != " " && $0 != "-" }
        return (4...10).contains(tight.count) && tight.filter(\.isNumber).count >= 4
            && tight.allSatisfy { $0.isASCII && ($0.isNumber || $0.isUppercase) }
    }
}
