import Foundation
import Testing
@testable import AppModel
@testable import Core

private final class FakeTunnel: Tunnel {
    let did = Locked<[String]>([])
    let isOpen = Locked(false)

    func id(secret: Data) throws -> String { String(repeating: "a", count: 64) }

    func open(secret: Data, phones: Set<String>, server: Int) async throws {
        isOpen.with { $0 = true }
        let names = phones.map { $0.prefix(2) }.sorted().joined(separator: "+")
        did.with { $0.append("open for \(names) to \(server)") }
    }

    func close() async { isOpen.with { $0 = false } }
    func back(from source: Int) -> PhoneAddress? { source == 7 ? PhoneAddress(host: "127.0.0.1", port: 9) : nil }
}

@MainActor @Suite struct AnywhereModelTests {
    private let tunnel = FakeTunnel()
    private let live = LivePhone()
    private let store = MemoryStore()
    private let defaults = UserDefaults(suiteName: "anywhere-\(UUID().uuidString)") ?? .standard
    private let id = String(repeating: "b", count: 64)

    private func wait(for condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func itIsOffUntilThePersonTurnsItOn() async throws {
        var paired: PairedPhone? = PairedPhone(fingerprint: Fingerprint(publicKey: [1]), name: "Pixel 8")
        let model = AnywhereModel(
            tunnel: tunnel, live: live, store: store, defaults: defaults, phones: { paired.map { [$0] } ?? [] }
        )
        model.serverChanged(to: 5000)
        let said = Locked<[String]>([])
        let line = live.opened {} say: { text in said.with { $0.append(text) } }
        _ = live.received(.ready(port: 1), on: line, from: "10.0.0.2")
        _ = live.received(.anywhere(id), on: line, from: "10.0.0.2")
        try await wait { said.with { $0.last?.contains("\"off\"") == true } }
        #expect(tunnel.did.with { $0.isEmpty } && model.state == .off)

        model.turn(on: true)
        try await wait { model.state == .ready }
        #expect(tunnel.did.with { Set($0) } == ["open for bb to 5000"])
        #expect(said.with { $0.last?.contains(String(repeating: "a", count: 64)) == true })

        // Another phone has to be allowed again.
        paired = PairedPhone(fingerprint: Fingerprint(publicKey: [2]), name: "Another")
        model.phonesChanged()
        try await wait { model.state == .off && !tunnel.isOpen.with { $0 } }
        #expect(!model.isOn)
    }

    /// The answer while pairing counts for the new phone, whatever was set for the one before.
    @Test func pairingSetsItForTheNewPhone() async throws {
        var paired = PairedPhone(fingerprint: Fingerprint(publicKey: [1]), name: "Old")
        let model = AnywhereModel(tunnel: tunnel, live: live, store: store, defaults: defaults, phones: { [paired] })
        model.serverChanged(to: 5000)
        model.paired(isAllowed: true)
        let said = Locked<[String]>([])
        let old = live.opened {} say: { text in said.with { $0.append(text) } }
        _ = live.received(.ready(port: 1), on: old, from: "10.0.0.2")
        _ = live.received(.anywhere(id), on: old, from: "10.0.0.2")
        try await wait { model.state == .ready }
        let heard = said.with { $0.count }

        // The app hears of the new phone after the answer, while the old one is still on the line.
        paired = PairedPhone(fingerprint: Fingerprint(publicKey: [2]), name: "New")
        model.paired(isAllowed: true)
        model.phonesChanged()
        try await wait { model.state == .waitingForPhone && !tunnel.isOpen.with { $0 } }
        #expect(model.isOn && said.with { $0.count } == heard)

        let new = live.opened {}
        _ = live.received(.ready(port: 1), on: new, from: "10.0.0.3")
        _ = live.received(.anywhere(String(repeating: "c", count: 64)), on: new, from: "10.0.0.3")
        try await wait { model.state == .ready }
        #expect(tunnel.did.with { $0.last } == "open for cc to 5000")

        paired = PairedPhone(fingerprint: Fingerprint(publicKey: [3]), name: "Third")
        model.paired(isAllowed: false)
        model.phonesChanged()
        try await wait { model.state == .off }
        #expect(!model.isOn)
    }

    /// The phone had left the Wi-Fi before the switch was turned on, so it could not find this Mac.
    @Test func itIsNotReadyBeforeThePhoneKnowsTheWay() async throws {
        let paired = PairedPhone(fingerprint: Fingerprint(publicKey: [1]), name: "Pixel 8")
        let model = AnywhereModel(tunnel: tunnel, live: live, store: store, defaults: defaults, phones: { [paired] })
        model.serverChanged(to: 5000)
        let line = live.opened {}
        _ = live.received(.ready(port: 1), on: line, from: "10.0.0.2")
        _ = live.received(.anywhere(id), on: line, from: "10.0.0.2")
        try await wait { store.read("anywhere") != nil }
        live.closed(line)

        model.turn(on: true)
        try await wait { tunnel.isOpen.with { $0 } }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.state == .waitingForPhone)

        let home = live.opened {}
        _ = live.received(.ready(port: 1), on: home, from: "10.0.0.2")
        _ = live.received(.anywhere(id), on: home, from: "10.0.0.2")
        try await wait { model.state == .ready }
    }

    /// Whoever has it on already does not have to turn it on or go home again.
    @Test func whatTheEarlierVersionKnewStillCounts() async throws {
        let paired = PairedPhone(fingerprint: Fingerprint(publicKey: [1]), name: "Pixel 8")
        let fingerprint = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(paired.fingerprint), options: .fragmentsAllowed
        )
        store.write("anywhere", try JSONSerialization.data(withJSONObject: [
            "secret": Data(repeating: 9, count: 32).base64EncodedString(), "phone": id, "paired": fingerprint,
            "isToldToPhone": true
        ]))
        defaults.set(true, forKey: "isReachableFromAnywhere")
        let model = AnywhereModel(tunnel: tunnel, live: live, store: store, defaults: defaults, phones: { [paired] })
        model.phonesChanged()
        model.serverChanged(to: 5000)
        try await wait { model.state == .ready }
        #expect(model.isOn && tunnel.did.with { $0 } == ["open for bb to 5000"])
    }

    @Test func severalPhonesComeThroughOneTunnel() async throws {
        let (one, two) = (
            PairedPhone(fingerprint: Fingerprint(publicKey: [1]), name: "One"),
            PairedPhone(fingerprint: Fingerprint(publicKey: [2]), name: "Two")
        )
        let saved = Locked([one, two])
        let turns = PhoneTurns { one.fingerprint }
        let model = AnywhereModel(
            tunnel: tunnel, live: live, turns: turns, store: store, defaults: defaults, phones: { saved.with { $0 } }
        )
        model.serverChanged(to: 5000)
        let line = live.opened {}
        _ = live.received(.ready(port: 1), on: line, from: "10.0.0.2")
        model.turn(on: true)
        model.heard(id, from: one.fingerprint)
        // The other one waits, and was not allowed yet.
        let said = Locked<[String]>([])
        _ = turns.opened(by: two.fingerprint, say: { text in said.with { $0.append(text) } }, hangUp: {})
        let other = String(repeating: "c", count: 64)
        model.heard(other, from: two.fingerprint)
        try await wait { model.state == .ready }
        #expect(tunnel.did.with { $0 } == ["open for bb to 5000"] && said.with { $0.last?.contains("off") == true })
        // Now that one is in use, and gets it as well.
        saved.with { $0 = [two, one] }
        model.phonesChanged()
        try await wait { model.state == .off }
        #expect(!model.isOn)
        model.turn(on: true)
        try await wait { tunnel.did.with { $0.last } == "open for bb+cc to 5000" }
        // Nobody else does.
        model.heard(String(repeating: "d", count: 64), from: Fingerprint(publicKey: [3]))
        saved.with { $0 = [two] }
        model.phonesChanged()
        try await wait { tunnel.did.with { $0.last } == "open for cc to 5000" }
    }

    @Test func aPhoneThroughTheTunnelIsReachedThroughIt() {
        let model = AnywhereModel(tunnel: tunnel, live: live, store: store, defaults: defaults, phones: { [] })
        let line = live.opened {}
        _ = live.received(.ready(port: 5), on: line, from: "127.0.0.1", source: 7)
        #expect(live.address == PhoneAddress(host: "127.0.0.1", port: 9))
        let home = live.opened {}
        _ = live.received(.ready(port: 5), on: home, from: "10.0.0.2", source: 8)
        #expect(live.address == PhoneAddress(host: "10.0.0.2", port: 5))
        #expect(!model.isOn)
    }
}
