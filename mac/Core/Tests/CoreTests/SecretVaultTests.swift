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

    @Test func movesInFromTheEarlierVersion() throws {
        for (index, name) in (SecretVault.needed + SecretVault.helpful).enumerated() {
            store.write(name, Data([UInt8(index)]))
        }
        store.refused.with { $0 = ["anywhere"] }
        let vault = vault()
        #expect(try vault.read("device-key") == Data([0]) && vault.read("control-key") == Data([3]))
        #expect(try vault.read("anywhere") == nil)
        #expect(store.memory.read("device-key") == nil, "no second copy of a key stays behind")
        #expect(store.asked.with { $0.count } == 5)
        #expect(try self.vault().read("paired-phones") == Data([1]))
    }

    @Test func aNoWhileMovingLosesNothing() throws {
        store.write("device-key", Data([1]))
        store.write("paired-phones", Data([2]))
        store.refused.with { $0 = ["paired-phones"] }
        #expect(throws: AskingStore.Refusal.self) { try vault().read("device-key") }
        #expect(store.memory.read("device-key") == Data([1]) && store.memory.read("vault") == nil)
    }
}
