import Foundation
import Testing
@testable import Core

/// Like the Keychain: every reading is a question to the person, who may say no.
private final class AskingStore: SecretStore, @unchecked Sendable {
    struct Refusal: Error {}
    let memory = MemoryStore()
    let asked = Locked<[String]>([])
    let refused = Locked<Set<String>>([])

    func read(_ name: String) throws -> Data? {
        guard let value = memory.read(name) else { return nil }
        asked.with { $0.append(name) }
        if refused.with({ $0.contains(name) }) { throw Refusal() }
        return value
    }

    func write(_ name: String, _ value: Data) { memory.write(name, value) }
    func remove(_ name: String) { memory.remove(name) }
}

@Suite struct SecretVaultTests {
    private let store = AskingStore()
    private let time = Locked(Date(timeIntervalSince1970: 0))
    private func vault() -> SecretVault { SecretVault(store: store, now: { [time] in time.with { $0 } }) }

    @Test func everythingIsInOneItemThatIsReadOnce() throws {
        let first = vault()
        try first.write("device-key", Data([1]))
        try first.write("anywhere", Data([2]))
        let second = vault()
        for _ in 0..<5 {
            #expect(try second.read("device-key") == Data([1]) && second.read("anywhere") == Data([2]))
        }
        #expect(store.asked.with { $0 } == ["vault"])
        try second.remove("anywhere")
        #expect(try vault().read("anywhere") == nil)
    }

    @Test func aNoIsNotAskedAgainRightAway() throws {
        try vault().write("device-key", Data([1]))
        store.refused.with { $0 = ["vault"] }
        let vault = vault()
        for _ in 0..<5 { #expect(throws: AskingStore.Refusal.self) { try vault.read("device-key") } }
        // And nothing is overwritten that could not be read.
        #expect(throws: AskingStore.Refusal.self) { try vault.write("anywhere", Data([2])) }
        #expect(store.asked.with { $0 } == ["vault"])
        store.refused.with { $0 = [] }
        time.with { $0 += 11 }
        #expect(try vault.read("device-key") == Data([1]))
    }

    /// Even a look at them would make macOS ask for the password.
    @Test func leavesTheItemsOfEarlierVersionsAlone() throws {
        store.write("device-key", Data([1]))
        let vault = vault()
        #expect(try vault.read("device-key") == nil)
        try vault.write("device-key", Data([2]))
        #expect(try self.vault().read("device-key") == Data([2]) && store.memory.read("device-key") == Data([1]))
        #expect(store.asked.with { $0 } == ["vault"])
    }
}
