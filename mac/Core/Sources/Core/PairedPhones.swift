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

/// The phones this Mac trusts. Version 1 keeps one, but they are saved as a list so that more
/// can be allowed later without changing what is stored.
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

    /// The rule for the main server: only a phone that finished pairing.
    public func contains(_ fingerprint: Fingerprint) -> Bool {
        lock.withLock { phones.contains { $0.fingerprint == fingerprint } }
    }

    /// Trusts this phone and stops trusting any earlier one.
    public func replace(with phone: PairedPhone) throws {
        try save([phone])
    }

    /// Stops trusting every phone.
    public func removeAll() throws {
        try save([])
    }

    /// Saves first, so memory never says something the Keychain does not.
    private func save(_ new: [PairedPhone]) throws {
        try lock.withLock {
            try store.write(Self.item, JSONEncoder().encode(new))
            phones = new
        }
    }
}
