import Foundation

/// The phone wants to play this Mac's sound. See `sound.open.schema.json`.
public struct SoundRequest: Equatable, Sendable {
    /// Over the internet, less data arrives more steadily.
    public let isLow: Bool

    /// Samples per second, and channels. Each sample has two bytes, the lower one first.
    public var rate: Int { isLow ? 24_000 : 48_000 }
    public var channels: Int { isLow ? 1 : 2 }

    public init(isLow: Bool) { self.isLow = isLow }

    /// Refuses anything the schema refuses.
    init?(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              Set(object.keys) == ["v", "type", "id", "body"], object["v"] as? Int == 1,
              object["type"] as? String == "sound.open",
              let id = object["id"] as? String, FileOffer.isID(id, prefix: "msg_"),
              let body = object["body"] as? [String: Any], Set(body.keys) == ["quality"],
              let quality = body["quality"] as? String, ["high", "low"].contains(quality)
        else { return nil }
        self.init(isLow: quality == "low")
    }
}

/// The phone's voice on its way in: mono, 24,000 samples per second.
public enum Voice {
    public static let rate = 24_000
}
