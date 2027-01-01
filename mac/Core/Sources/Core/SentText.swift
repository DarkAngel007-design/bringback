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
    public private(set) var calendarDay: String?
    public private(set) var calendarTime: String?

    public init?(calendar title: String, day: String, time: String?) {
        guard !title.isEmpty, title.count <= 100,
              day.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}/) != nil,
              time == nil || time?.wholeMatch(of: /(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?/) != nil
        else { return nil }
        self.init(title)
        calendarDay = day
        calendarTime = time
    }

    /// Nil if it is empty or too long. A link opens only if `opens` is asked for.
    public init?(_ text: String, opens: Bool = false) {
        guard (1...Self.longest).contains(text.unicodeScalars.count) else { return nil }
        self.text = text
        self.opens = opens && Self.link(text) != nil
    }

    /// Refuses anything the schema refuses.
    init?(json: Data) {
        guard let object = MessageText.object(json),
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
        var body: [String: Any] = ["text": text, "open": opens]
        body["calendar_day"] = calendarDay
        body["calendar_time"] = calendarTime
        return try JSONSerialization.data(withJSONObject: [
            "v": 1, "type": "text.send", "id": "msg_" + UUID().uuidString.lowercased(),
            "body": body
        ])
    }

    /// The link, if the text is one web link and nothing else. Other kinds could start other apps.
    public var link: URL? { Self.link(text) }

    /// Whether the link leads to this Mac or to a device in the same network, such as the router.
    ///
    /// Every app on the phone can share a link. Opening such a one by itself could change the settings of a device
    /// that trusts whoever is at home. So it only goes to the clipboard.
    public var isNearby: Bool {
        guard let host = link?.host()?.lowercased() else { return false }
        return Self.isNearby(host.trimmingCharacters(in: ["[", "]", "."]))
    }

    private static func isNearby(_ host: String) -> Bool {
        var four = in_addr()
        // Reads 127.1, 0x7f000001 and 2130706433 too, as a browser does.
        if inet_aton(host, &four) != 0 { return isNearby(UInt32(bigEndian: four.s_addr)) }
        var six = in6_addr()
        if inet_pton(AF_INET6, String(host.prefix { $0 != "%" }), &six) == 1 {
            let bytes = withUnsafeBytes(of: six) { Array($0) }
            // Zeros at the front: this Mac itself, or an old address written in the new way.
            if bytes.prefix(10).allSatisfy({ $0 == 0 }) {
                return isNearby(bytes.suffix(4).reduce(0) { $0 << 8 | UInt32($1) }) || bytes[10] != 0xFF
            }
            return bytes[0] & 0xFE == 0xFC || (bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80)
        }
        let endings = [".local", ".localhost", ".lan", ".home", ".internal", ".home.arpa", ".box"]
        return !host.contains(".") || endings.contains { host.hasSuffix($0) }
    }

    private static func isNearby(_ address: UInt32) -> Bool {
        let ranges: [(UInt32, Int)] = [
            (0x0000_0000, 8), (0x0A00_0000, 8), (0x6440_0000, 10), (0x7F00_0000, 8), (0xA9FE_0000, 16),
            (0xAC10_0000, 12), (0xC0A8_0000, 16), (0xE000_0000, 3)
        ]
        return ranges.contains { address >> (32 - $1) == $0 >> (32 - $1) }
    }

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
