import Foundation

/// Keeps all secrets of the app in one item of another store, and reads it only once.
///
/// macOS asks the person about each item in the Keychain, and does so again on every try after a no. With
/// one item, made by the signed app itself, there is mostly none.
///
/// Builds before this one had an item for each secret, and no signature. macOS ties an item to the app that
/// made it, so moving those over would mean two passwords for each. They are left alone, and the person pairs
/// once more instead.
public final class SecretVault: SecretStore, @unchecked Sendable {
    static let item = "vault"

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
            let found = loaded ?? [:]
            values = found
            refusal = nil
            return found
        } catch {
            refusal = (error, now())
            throw error
        }
    }
}
