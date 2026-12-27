import Core
import Foundation

/// Alerts on their way to the phone. Each waits in a folder of its own until the phone has saved it, also when this
/// Mac was offline or the app was closed.
actor AlertPost {
    /// Hands one over, and throws if it did not arrive.
    typealias Send = @Sendable (Data) async throws -> Void

    static let lasts: TimeInterval = 30 * 24 * 60 * 60
    static let most = 100

    private let folder: URL
    private let send: Send
    private var isSending = false

    init(folder: URL, send: @escaping Send) {
        self.folder = folder
        self.send = send
    }

    /// Saved first, because whoever takes the Mac may close it in the next moment.
    func add(_ alert: GuardAlert) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        // The names sort by time.
        let name = String(format: "%012d-%@.json", Int(alert.date.timeIntervalSince1970), alert.id)
        try alert.message().write(to: folder.appending(path: name), options: .atomic)
        for old in waiting().dropLast(Self.most) { try? FileManager.default.removeItem(at: old) }
    }

    /// The oldest first. Stops at the first that does not arrive, and returns how many still wait.
    @discardableResult
    func flush(now: Date = .now) async -> Int {
        guard !isSending else { return waiting().count }
        isSending = true
        defer { isSending = false }
        while let next = waiting().first {
            do {
                if let date = Self.date(of: next), now.timeIntervalSince(date) < Self.lasts {
                    try await send(Data(contentsOf: next))
                }
                try FileManager.default.removeItem(at: next)
            } catch { break }
        }
        return waiting().count
    }

    /// The phone that they were for is not paired any more.
    func forget() { waiting().forEach { try? FileManager.default.removeItem(at: $0) } }

    private func waiting() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func date(of file: URL) -> Date? {
        file.lastPathComponent.split(separator: "-").first.flatMap { Double($0) }.map(Date.init(timeIntervalSince1970:))
    }
}
