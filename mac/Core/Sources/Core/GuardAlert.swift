import Foundation

/// Something happened at this Mac while it was locked and watched. See `protocol/schemas/guard.alert.schema.json`.
public struct GuardAlert: Equatable, Sendable {
    public enum What: String, Sendable, CaseIterable {
        case touched
        case wrongPassword = "wrong_password"
        case unplugged
        case lidOpened = "lid_opened"
        case lidClosed = "lid_closed"
        /// With the right password, at the Mac itself. A finger is the owner's, and no alert.
        case unlocked
    }

    public let id: String
    public let what: What
    public let date: Date
    /// A JPEG. Nil if none could be taken.
    public let photo: Data?

    public init(_ what: What, at date: Date, photo: Data?) {
        id = "msg_" + UUID().uuidString.lowercased()
        self.what = what
        self.date = date
        // The phone refuses anything longer.
        self.photo = photo.flatMap { $0.count <= 2_900_000 ? $0 : nil }
    }

    public func message() throws -> Data {
        var body: [String: Any] = ["what": what.rawValue, "at": Int(date.timeIntervalSince1970)]
        if let photo { body["photo"] = photo.base64EncodedString() }
        return try JSONSerialization.data(withJSONObject: ["v": 1, "type": "guard.alert", "id": id, "body": body])
    }
}
