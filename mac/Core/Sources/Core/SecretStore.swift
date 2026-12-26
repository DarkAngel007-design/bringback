import Foundation
import Security

/// Somewhere to keep small secrets. The app uses the Keychain, and tests use memory.
public protocol SecretStore: Sendable {
    /// Returns nil only when nothing was saved. Any other problem is thrown, so a locked
    /// Keychain is never mistaken for an empty one.
    func read(_ name: String) throws -> Data?
    func write(_ name: String, _ value: Data) throws
    func remove(_ name: String) throws
}

public struct KeychainError: Error, CustomStringConvertible {
    public let status: OSStatus

    public var description: String {
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "The Keychain refused: \(reason) (\(status))"
    }
}

/// Keeps secrets in the user's Keychain. They stay on this Mac and never sync to iCloud.
public struct KeychainStore: SecretStore {
    private let service: String

    /// `service` groups the app's items together. It is the name shown in Keychain Access.
    public init(service: String = AppInfo.name) {
        self.service = service
    }

    public func read(_ name: String) throws -> Data? {
        var query = item(name)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return data
    }

    public func write(_ name: String, _ value: Data) throws {
        let update = SecItemUpdate(item(name) as CFDictionary, [kSecValueData: value] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw KeychainError(status: update) }
        var new = item(name)
        new[kSecValueData] = value
        let added = SecItemAdd(new as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
    }

    public func remove(_ name: String) throws {
        let status = SecItemDelete(item(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    private func item(_ name: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: name,
            kSecAttrSynchronizable: false
        ]
    }
}

/// Forgets everything when the program ends. For tests and development tools.
public final class MemoryStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    public init() {}

    public func read(_ name: String) -> Data? { lock.withLock { values[name] } }
    public func write(_ name: String, _ value: Data) { lock.withLock { values[name] = value } }
    public func remove(_ name: String) { lock.withLock { values[name] = nil } }
}
