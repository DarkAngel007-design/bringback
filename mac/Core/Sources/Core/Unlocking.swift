import Foundation

/// How it went when the phone wanted to unlock this Mac. See `protocol/schemas/unlock.reply.schema.json`.
public enum UnlockResult: String, Sendable {
    case unlocked
    /// macOS did not take the password.
    case wrong
    /// Too many wrong ones. Somebody has to unlock it here.
    case paused
    case failed
}

/// The password from the phone. It has no description, so that it cannot end up in a log by accident.
public struct UnlockPassword: Sendable, CustomStringConvertible, CustomReflectable {
    public let text: String
    public var description: String { "a password" }
    public var customMirror: Mirror { Mirror(self, children: []) }

    /// Refuses anything the schema refuses.
    init?(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              Set(object.keys) == ["v", "type", "id", "body"], object["v"] as? Int == 1,
              object["type"] as? String == "unlock.ask",
              let id = object["id"] as? String, FileOffer.isID(id, prefix: "msg_"),
              let body = object["body"] as? [String: Any], Set(body.keys) == ["password"],
              let text = body["password"] as? String, (1...200).contains(text.unicodeScalars.count),
              // A return in it would send half of it.
              !text.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
        else { return nil }
        self.text = text
    }
}
