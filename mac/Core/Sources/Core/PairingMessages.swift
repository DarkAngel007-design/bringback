import Foundation

/// The text of the QR code. See `protocol/schemas/pair.qr.schema.json`.
public struct PairingOffer: Codable, Equatable, Sendable {
    public let hosts: [String]
    public let port: Int
    public let key: Fingerprint
    let secret: String
    private(set) var v = 1

    /// What to draw as a QR code. It holds the secret, so never log it.
    public func qrContent() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// See `protocol/schemas/pair.request.schema.json`.
struct PairRequest {
    let secret: String
    let name: String

    /// Refuses anything the schema refuses, because this comes from a device we do not trust yet.
    init?(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              Set(object.keys) == ["v", "secret", "name"],
              let fields = try? JSONDecoder().decode(Fields.self, from: json),
              fields.v == 1, PairingSecret(hex: fields.secret) != nil, Self.isSafe(name: fields.name)
        else { return nil }
        secret = fields.secret
        name = fields.name
    }

    private struct Fields: Decodable {
        let v: Int
        let secret: String
        let name: String
    }

    /// The name is shown beside the code, so it must not be able to hide or reorder text.
    private static func isSafe(name: String) -> Bool {
        let hidden: [ClosedRange<UInt32>] = [
            0x00...0x1F, 0x7F...0x9F, 0x200B...0x200F, 0x2028...0x202E, 0x2066...0x2069
        ]
        return (1...64).contains(name.unicodeScalars.count)
            && !name.allSatisfy(\.isWhitespace)
            && !name.unicodeScalars.contains { scalar in hidden.contains { $0.contains(scalar.value) } }
    }
}

/// See `protocol/schemas/pair.reply.schema.json`.
enum PairReply: Equatable {
    case compare
    case paired
    case refused(message: String, nextStep: String)

    var http: LinkReply {
        var values: [String: Any] = ["v": 1]
        switch self {
        case .compare: values["state"] = "compare"
        case .paired: values["state"] = "paired"
        case .refused(let message, let nextStep):
            values["state"] = "refused"
            values["message"] = message
            values["next_step"] = nextStep
            return LinkReply(status: 403, json: values)
        }
        return LinkReply(status: 200, json: values)
    }

    static let badRequest = refused(
        message: "The Mac did not understand this phone.",
        nextStep: "Update \(AppInfo.name) on both devices, then try again."
    )
    static let wrongSecret = refused(
        message: "This QR code is not the one on the Mac.",
        nextStep: "Scan the code that the Mac is showing now."
    )
    static let alreadyUsed = refused(
        message: "Another device has already used this QR code.",
        nextStep: "If that was not you, cancel on the Mac. Then show a new code and scan it."
    )
    static let declined = refused(
        message: "Pairing was cancelled on the Mac.",
        nextStep: "To try again, show a new code on the Mac and scan it."
    )
    static let expired = refused(
        message: "This QR code has expired.",
        nextStep: "Show a new code on the Mac and scan it again."
    )
    static let notSaved = refused(
        message: "The Mac could not save this phone.",
        nextStep: "Unlock the Mac's Keychain, then show a new code and scan it."
    )
}
