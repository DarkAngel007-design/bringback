import Foundation
import Security
import Testing
@testable import Core

/// A Keychain that is locked: nothing can be read or saved.
private struct LockedStore: SecretStore {
    func read(_ name: String) throws -> Data? { throw KeychainError(status: errSecInteractionNotAllowed) }
    func write(_ name: String, _ value: Data) throws { throw KeychainError(status: errSecInteractionNotAllowed) }
    func remove(_ name: String) throws { throw KeychainError(status: errSecInteractionNotAllowed) }
}

/// Reads fine, but cannot save.
private struct ReadOnlyStore: SecretStore {
    func read(_ name: String) -> Data? { nil }
    func write(_ name: String, _ value: Data) throws { throw KeychainError(status: errSecDiskFull) }
    func remove(_ name: String) {}
}

@Suite struct StorageTests {
    @Test func identityIsTheSameAfterARestart() throws {
        let store = MemoryStore()
        let first = try DeviceIdentity.loadOrCreate(in: store)
        #expect(try DeviceIdentity.loadOrCreate(in: store).fingerprint == first.fingerprint)
    }

    @Test func lockedKeychainNeverMakesANewIdentity() {
        #expect(throws: KeychainError.self) { try DeviceIdentity.loadOrCreate(in: LockedStore()) }
        #expect(throws: KeychainError.self) { try PairedPhones(store: LockedStore()) }
    }

    @Test func damagedIdentityIsAnErrorAndIsKept() {
        let store = MemoryStore()
        store.write("device-key", Data("damaged".utf8))
        #expect(throws: (any Error).self) { try DeviceIdentity.loadOrCreate(in: store) }
        #expect(store.read("device-key") == Data("damaged".utf8))
    }

    @Test func pairedPhoneSurvivesARestart() throws {
        let store = MemoryStore()
        let phone = PairedPhone(fingerprint: try DeviceIdentity.generate().fingerprint, name: "Pixel 8")
        try PairedPhones(store: store).add(phone)
        let reloaded = try PairedPhones(store: store)
        #expect(reloaded.current == phone)
        try reloaded.removeAll()
        #expect(!reloaded.contains(phone.fingerprint))
        #expect(try PairedPhones(store: store).current == nil)
    }

    @Test func severalPhonesTakeTurns() throws {
        let store = MemoryStore()
        let phones = try PairedPhones(store: store)
        let (one, two, three) = (phone(1), phone(2), phone(3))
        for phone in [one, two, three] { try phones.add(phone) }
        #expect(phones.all == [three, two, one])
        #expect(try phones.use(one.fingerprint) && phones.all == [one, three, two])
        #expect(try PairedPhones(store: store).all == [one, three, two])
        #expect(try !phones.use(phone(4).fingerprint) && phones.current == one)
        // Pairing again changes the name, and does not make a second one.
        let renamed = PairedPhone(fingerprint: two.fingerprint, name: "Renamed", pairedAt: two.pairedAt)
        try phones.add(renamed)
        #expect(phones.all == [renamed, one, three])
        try phones.remove(two.fingerprint)
        #expect(phones.all == [one, three] && !phones.contains(two.fingerprint))
    }

    private func phone(_ key: UInt8) -> PairedPhone {
        PairedPhone(
            fingerprint: Fingerprint(publicKey: [key]), name: "Phone \(key)", pairedAt: Date(timeIntervalSince1970: 0)
        )
    }

    @Test func phoneThatCouldNotBeSavedIsNotTrusted() throws {
        let phones = try PairedPhones(store: ReadOnlyStore())
        let phone = PairedPhone(fingerprint: try DeviceIdentity.generate().fingerprint, name: "Pixel 8")
        #expect(throws: KeychainError.self) { try phones.add(phone) }
        #expect(!phones.contains(phone.fingerprint))
    }

    @Test func realKeychainSavesUpdatesAndRemoves() throws {
        // A name of its own, so this can never touch the app's real items.
        let keychain = KeychainStore(service: "\(AppInfo.name) tests \(UUID())")
        defer { try? keychain.remove("item") }
        #expect(try keychain.read("item") == nil)
        try keychain.write("item", Data("one".utf8))
        #expect(try keychain.read("item") == Data("one".utf8))
        try keychain.write("item", Data("two".utf8))
        #expect(try keychain.read("item") == Data("two".utf8))
        try keychain.remove("item")
        #expect(try keychain.read("item") == nil)
        try keychain.remove("item")
    }

    @Test func addressesAreOnesAPhoneCouldUse() throws {
        for address in try LocalAddress.reachable() {
            #expect(!address.hasPrefix("127."))
            #expect(address.split(separator: ".").count == 4)
        }
    }
}
