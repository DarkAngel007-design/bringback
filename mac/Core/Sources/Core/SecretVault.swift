import Foundation

/// Keeps all secrets of the app in one item of another store, and reads it only once.
///
/// macOS asks the person about each item in the Keychain, and does so again on every try after a no. With
/// one item there is at most one question, and mostly none.
public final class SecretVault: SecretStore, @unchecked Sendable {
    static let item = "vault"
    /// Items of earlier versions. Without the first two there is no pairing, so they must not get lost.
    static let needed = ["device-key", "paired-phones"]
    static let helpful = ["remote-key", "control-key", "anywhere"]

    private let store: any SecretStore
    private let patience: TimeInterval
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var values: [String: Data]?
    private var refusal: (error: any Error, time: Date)?

    /// After a no, everybody who asks within `patience` seconds gets that same answer, and the person is
    /// left alone.
    public init(
        store: any SecretStore = KeychainStore(), patience: TimeInterval = 10,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.patience = patience
        self.now = now
    }

    public func read(_ name: String) throws -> Data? {
        try lock.withLock { try load()[name] }
    }

    public func write(_ name: String, _ value: Data) throws {
        try change { $0[name] = value }
    }

    public func remove(_ name: String) throws {
        try change { $0[name] = nil }
    }

    /// Saved first, so that memory never says something the Keychain does not.
    private func change(_ edit: (inout [String: Data]) -> Void) throws {
        try lock.withLock {
            let before = try load()
            var after = before
            edit(&after)
            guard after != before else { return }
            try store.write(Self.item, JSONEncoder().encode(after))
            values = after
        }
    }

    private func load() throws -> [String: Data] {
        if let values { return values }
        if let refusal, now().timeIntervalSince(refusal.time) < patience { throw refusal.error }
        do {
            let loaded = try store.read(Self.item).map { try JSONDecoder().decode([String: Data].self, from: $0) }
            let found = try loaded ?? moveIn()
            values = found
            refusal = nil
            return found
        } catch {
            refusal = (error, now())
            throw error
        }
    }

    /// Takes over what an earlier version has left. Nothing is removed before all of it is safe in here.
    private func moveIn() throws -> [String: Data] {
        var found: [String: Data] = [:]
        for name in Self.needed { found[name] = try store.read(name) }
        // The person can allow these again on the phone, so a no is no reason to stop.
        for name in Self.helpful { found[name] = (try? store.read(name)) ?? nil }
        guard !found.isEmpty else { return found }
        try store.write(Self.item, JSONEncoder().encode(found))
        for name in Self.needed + Self.helpful { try? store.remove(name) }
        return found
    }
}
