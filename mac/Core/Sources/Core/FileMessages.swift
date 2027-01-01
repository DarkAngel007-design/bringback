import Crypto
import Foundation

/// A file that one device wants to send. See `protocol/schemas/file.offer.schema.json`.
struct FileOffer: Codable, Equatable, Sendable {
    let fileID: String
    let name: String
    let size: Int64
    let sha256: String
    var shareAction: String?
    let mimeType: String

    enum CodingKeys: String, CodingKey {
        case fileID = "file_id"
        case name
        case size = "size_bytes"
        case sha256
        case shareAction = "share_action"
        case mimeType = "mime_type"
    }

    init(name: String, size: Int64, sha256: String, mimeType: String) {
        fileID = "file_" + UUID().uuidString.lowercased()
        self.name = name
        self.size = size
        self.sha256 = sha256
        self.mimeType = mimeType
    }

    /// Reads a whole `file.offer` message, and refuses anything the schema refuses.
    init?(json: Data) {
        struct Envelope: Decodable {
            let v: Int
            let type: String
            let id: String
            let jobID: String?
            let body: FileOffer
            enum CodingKeys: String, CodingKey { case v, type, id, body, jobID = "job_id" }
        }
        guard let object = MessageText.object(json),
              Set(object.keys).subtracting(["job_id"]) == ["v", "type", "id", "body"],
              let body = object["body"] as? [String: Any],
              body["share_action"] == nil || ["open", "transcribe"].contains(body["share_action"] as? String ?? ""),
              Set(body.keys).subtracting(["share_action"]) == ["file_id", "name", "size_bytes", "sha256", "mime_type"],
              let envelope = try? JSONDecoder().decode(Envelope.self, from: json),
              envelope.v == 1, envelope.type == "file.offer",
              Self.isID(envelope.id, prefix: "msg_"),
              object["job_id"] == nil || envelope.jobID.map({ Self.isID($0, prefix: "job_") }) == true,
              envelope.body.isValid
        else { return nil }
        self = envelope.body
    }

    func message() throws -> Data {
        struct Envelope: Encodable {
            let v = 1
            let type = "file.offer"
            let id = "msg_" + UUID().uuidString.lowercased()
            let body: FileOffer
        }
        return try JSONEncoder().encode(Envelope(body: self))
    }

    static func isID(_ text: String, prefix: String) -> Bool {
        text.hasPrefix(prefix) && (6...64).contains(text.utf8.count) && text.utf8.allSatisfy { byte in
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
                || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
                || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-")
        }
    }

    /// As the schema says. It also leaves room to calculate with, because a sum that is too large ends the app.
    static let largest: Int64 = 9_007_199_254_740_991

    private var isValid: Bool {
        Self.isID(fileID, prefix: "file_")
            && Self.isSafe(name: name)
            && (0...Self.largest).contains(size)
            && [UInt8](hexDigits: sha256)?.count == 32
            && (3...127).contains(mimeType.utf8.count)
            && mimeType.range(of: "^[a-z]+/[0-9A-Za-z!#$&^_.+/-]*\\z", options: .regularExpression) != nil
    }

    /// The name as it is shown and saved here. Nothing in it is invisible, turns the letters around or hides the file:
    /// "photo\u{202E}gpj.app" would look like a picture, and nobody sees a file that begins with a dot.
    var cleanName: String { Self.clean(name) }

    static func clean(_ name: String) -> String {
        let tricks: [ClosedRange<UInt32>] = [
            0x80...0x9F, 0xAD...0xAD, 0x61C...0x61C, 0x200B...0x200B, 0x200E...0x200F, 0x2028...0x202E,
            0x2060...0x2060, 0x2066...0x2069, 0xFEFF...0xFEFF
        ]
        let kept = name.unicodeScalars.filter { scalar in !tricks.contains { $0.contains(scalar.value) } }
        let clean = String(String.UnicodeScalarView(kept))
        if clean.allSatisfy(\.isWhitespace) { return "file" }
        return clean.hasPrefix(".") ? "_" + clean : clean
    }

    /// A bare name, never a path.
    static func isSafe(name: String) -> Bool {
        (1...255).contains(name.unicodeScalars.count) && name != "." && name != ".."
            && !name.unicodeScalars.contains { $0 == "/" || $0 == "\\" || $0.value < 0x20 || $0.value == 0x7F }
    }
}

/// The receiver's answer. See `protocol/schemas/file.reply.schema.json`.
enum FileReply: Equatable, Sendable {
    /// Send the bytes from here on. Zero means from the start.
    case send(from: Int64)
    case done
    case refused(message: String, nextStep: String)

    var http: LinkReply {
        switch self {
        case .send(let offset): LinkReply(status: 200, json: ["v": 1, "state": "send", "offset": offset])
        case .done: LinkReply(status: 200, json: ["v": 1, "state": "done"])
        case .refused(let message, let nextStep):
            LinkReply(status: 409, json: ["v": 1, "state": "refused", "message": message, "next_step": nextStep])
        }
    }

    init?(json: String) {
        struct Fields: Decodable {
            let v: Int
            let state: String
            let offset: Int64?
            let message: String?
            let nextStep: String?
            enum CodingKeys: String, CodingKey { case v, state, offset, message, nextStep = "next_step" }
        }
        guard MessageText.isShallow(Data(json.utf8)),
              let fields = try? JSONDecoder().decode(Fields.self, from: Data(json.utf8)), fields.v == 1
        else {
            return nil
        }
        switch (fields.state, fields.offset, fields.message, fields.nextStep) {
        case ("send", let offset?, nil, nil) where offset >= 0: self = .send(from: offset)
        case ("done", nil, nil, nil): self = .done
        case ("refused", nil, let message?, let nextStep?): self = .refused(message: message, nextStep: nextStep)
        default: return nil
        }
    }

    static let badRequest = refused(
        message: "The other device did not understand this file.",
        nextStep: "Update \(AppInfo.name) on both devices, then try again."
    )
    static let couldNotSave = refused(
        message: "The file could not be saved.",
        nextStep: "Check that the folder for received files still exists and can be written to. Then send it again."
    )

    static func diskFull(missing: Int64) -> FileReply {
        let amount = ByteCountFormatter.string(fromByteCount: max(missing, 1_000_000), countStyle: .file)
        return refused(
            message: "There is not enough free space for this file. \(amount) more is needed.",
            nextStep: "Free up some space, then send it again. It continues where it stopped."
        )
    }
}
