import Foundation

/// A phone the person has approved.
public struct PairedPhone: Codable, Hashable, Sendable {
    public let fingerprint: Fingerprint
    public let name: String
    public let pairedAt: Date

    public init(fingerprint: Fingerprint, name: String, pairedAt: Date = Date()) {
        self.fingerprint = fingerprint
        self.name = name
        self.pairedAt = pairedAt
    }
}

/// The phones this Mac trusts. It uses one at a time, and that is the first one in the list.
public final class PairedPhones: @unchecked Sendable {
    private static let item = "paired-phones"
    private let lock = NSLock()
    private let store: any SecretStore
    private var phones: [PairedPhone]

    public init(store: any SecretStore) throws {
        self.store = store
        phones = try store.read(Self.item).map { try JSONDecoder().decode([PairedPhone].self, from: $0) } ?? []
    }

    public var current: PairedPhone? { lock.withLock { phones.first } }

    /// All of them, with the one in use first, and then the ones used last.
    public var all: [PairedPhone] { lock.withLock { phones } }

    /// The rule for the main server: only a phone that finished pairing.
    public func contains(_ fingerprint: Fingerprint) -> Bool {
        lock.withLock { phones.contains { $0.fingerprint == fingerprint } }
    }

    /// Trusts this phone and uses it from now on. The others stay saved.
    public func add(_ phone: PairedPhone) throws {
        try change { [phone] + $0.filter { $0.fingerprint != phone.fingerprint } }
    }

    /// Uses this phone from now on. Returns false if it is not a saved one.
    @discardableResult
    public func use(_ fingerprint: Fingerprint) throws -> Bool {
        guard contains(fingerprint) else { return false }
        try change { phones in
            phones.filter { $0.fingerprint == fingerprint } + phones.filter { $0.fingerprint != fingerprint }
        }
        return true
    }

    /// Stops trusting this phone. If it was in use, the one used before it is next.
    public func remove(_ fingerprint: Fingerprint) throws {
        try change { $0.filter { $0.fingerprint != fingerprint } }
    }

    /// Stops trusting every phone.
    public func removeAll() throws {
        try change { _ in [] }
    }

    /// Saves first, so memory never says something the Keychain does not.
    private func change(_ edit: ([PairedPhone]) -> [PairedPhone]) throws {
        try lock.withLock {
            let new = edit(phones)
            guard new != phones else { return }
            try store.write(Self.item, JSONEncoder().encode(new))
            phones = new
        }
    }
}
