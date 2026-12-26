import Foundation

/// One request from a connected device.
struct LinkRequest: Sendable {
    let method: String
    let path: String
    let body: Data
    /// The key the device proved it holds when it connected.
    let device: Fingerprint
}

struct LinkReply: Sendable {
    let status: Int
    let body: Data

    /// Every reply is JSON, even an empty one.
    init(status: Int, json: [String: Any] = [:]) {
        do {
            body = try JSONSerialization.data(withJSONObject: json, options: .sortedKeys)
            self.status = status
        } catch {
            body = Data("{}".utf8)
            self.status = 500
        }
    }
}

typealias RequestHandler = @Sendable (LinkRequest) async -> LinkReply
