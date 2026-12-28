import Crypto
import Foundation
import Testing
@testable import Core

@Suite struct RemoteGateTests {
    private final class World: @unchecked Sendable {
        let did = Locked<[RemoteAction]>([])
        let isOpen = Locked(false)
        let isWelcome = Locked(true)
        let time = Locked(Date(timeIntervalSince1970: 1_000))
    }

    private let world = World()
    private let store = MemoryStore()
    private let key = P256.Signing.PrivateKey()
    private let phone = Fingerprint(publicKey: [1])
    private let mac = Fingerprint(publicKey: [2])

    private func gate() -> RemoteGate {
        let hooks = RemoteGate.Hooks(
            ask: { [world] in world.isWelcome.with { $0 } },
            act: { [world] action in
                world.did.with { $0.append(action) }
                return RemoteStatus(
                    volume: 30, isAwake: action == .awake(true),
                    quick: .init(mayPress: true, isMuted: false, battery: .init(level: 82, isCharging: true))
                )
            },
            openUntil: { [world] end in world.isOpen.with { $0 = end != nil } }
        )
        return RemoteGate(store: store, hooks: hooks, now: { [world] in world.time.with { $0 } })
    }

    private func say(
        _ type: String, _ body: [String: Any] = [:], to gate: RemoteGate, as who: Fingerprint? = nil,
        knowsQuick: Bool = false
    ) async throws -> [String: Any] {
        let message: [String: Any] = ["v": 1, "type": type, "id": "msg_01HZR", "body": body]
        let json = try JSONSerialization.data(withJSONObject: message)
        let reply = await gate.answer(json, from: who ?? phone, mac: mac, knowsQuick: knowsQuick)
        let object = try JSONSerialization.jsonObject(with: reply.body) as? [String: Any]
        return object?["body"] as? [String: Any] ?? ["status": reply.status]
    }

    private func signature(
        _ nonce: Any?, for mac: Fingerprint, by key: P256.Signing.PrivateKey
    ) throws -> [String: Any] {
        let nonce = try #require(nonce as? String)
        let signed = try key.signature(for: RemoteGate.proof(mac: mac, nonce: nonce))
        return ["nonce": nonce, "signature": signed.derRepresentation.base64EncodedString()]
    }

    private func enrolled() async throws -> (RemoteGate, nonce: Any?) {
        let gate = gate()
        let body = ["key": key.publicKey.derRepresentation.base64EncodedString()]
        let reply = try await say("remote.enroll", body, to: gate)
        #expect(reply["state"] as? String == "ready")
        return (gate, reply["nonce"])
    }

    @Test func opensOnlyWithTheRightSignature() async throws {
        let (gate, nonce) = try await enrolled()
        let proof = try signature(nonce, for: mac, by: key)
        let opened = try await say("remote.open", proof, to: gate)
        let token = try #require(opened["token"] as? String)
        #expect(opened["state"] as? String == "open" && opened["volume"] as? Int == 30)
        #expect(world.isOpen.with { $0 })
        // The same answer does not work twice.
        #expect(try await say("remote.open", proof, to: gate)["state"] as? String == "ready")

        let louder = try await say("remote.command", ["token": token, "action": "volume", "value": 70], to: gate)
        #expect(louder["state"] as? String == "open" && louder["token"] == nil)
        _ = try await say("remote.command", ["token": token, "action": "lock"], to: gate)
        #expect(world.did.with { $0 } == [.status, .volume(70), .lock])

        _ = try await say("remote.command", ["token": token, "action": "close"], to: gate)
        #expect(world.isOpen.with { !$0 })
        let late = try await say("remote.command", ["token": token, "action": "lock"], to: gate)
        #expect(late["state"] as? String == "ready")
        #expect(world.did.with { $0.count } == 3)
    }

    /// Earlier versions of the phone app refuse an answer with anything new in it.
    @Test func onlyAPhoneThatKnowsThemHearsOfTheQuickControls() async throws {
        let (gate, nonce) = try await enrolled()
        let opened = try await say("remote.open", signature(nonce, for: mac, by: key), to: gate)
        let known: Set = ["state", "seconds", "volume", "awake", "guard"]
        #expect(Set(opened.keys) == known.union(["token"]))
        let token = try #require(opened["token"] as? String)
        func press(_ action: String, knowsQuick: Bool) async throws -> [String: Any] {
            try await say("remote.command", ["token": token, "action": action], to: gate, knowsQuick: knowsQuick)
        }
        #expect(try await Set(press("status", knowsQuick: false).keys) == known)
        let all = try await press("play", knowsQuick: true)
        #expect(all["media"] as? String == "on" && all["muted"] as? Bool == false)
        #expect(all["battery"] as? Int == 82 && all["charging"] as? Bool == true)
        for action in ["next", "previous", "mute_on", "mute_off", "display_off"] {
            _ = try await press(action, knowsQuick: true)
        }
        #expect(world.did.with { Array($0.dropFirst(2)) } == [
            .press(.play), .press(.next), .press(.previous), .mute(true), .mute(false), .displayOff
        ])
    }

    @Test func refusesEveryOtherWayIn() async throws {
        let (gate, first) = try await enrolled()
        // Another key, another Mac, and an old question.
        let wrongKey = try signature(first, for: mac, by: P256.Signing.PrivateKey())
        let second = try await say("remote.open", wrongKey, to: gate)
        #expect(second["state"] as? String == "ready")
        let wrongMac = try signature(second["nonce"], for: phone, by: key)
        let third = try await say("remote.open", wrongMac, to: gate)
        #expect(third["state"] as? String == "ready")
        world.time.with { $0 += RemotePurpose.remote.patience + 1 }
        #expect(try await say("remote.open", signature(third["nonce"], for: mac, by: key), to: gate)["state"] as? String
            == "ready")
        // Another phone, and a made-up token.
        let stranger = Fingerprint(publicKey: [3])
        #expect(try await say("remote.hello", to: gate, as: stranger)["state"] as? String == "off")
        let guess = ["token": String(repeating: "0", count: 64), "action": "lock"]
        #expect(try await say("remote.command", guess, to: gate)["state"] as? String == "ready")
        #expect(world.did.with { $0.isEmpty })
    }

    @Test func closesByItself() async throws {
        let (gate, nonce) = try await enrolled()
        let opened = try await say("remote.open", signature(nonce, for: mac, by: key), to: gate)
        let status: [String: Any] = ["token": try #require(opened["token"]), "action": "status"]
        world.time.with { $0 += RemotePurpose.remote.patience - 1 }
        #expect(try await say("remote.command", status, to: gate)["state"] as? String == "open")
        world.time.with { $0 += RemotePurpose.remote.patience - 1 }
        #expect(try await say("remote.command", status, to: gate)["state"] as? String == "open")
        world.time.with { $0 += RemotePurpose.remote.patience + 1 }
        #expect(try await say("remote.command", status, to: gate)["state"] as? String == "ready")
        #expect(world.isOpen.with { !$0 })
    }

    @Test func thePersonDecidesAndCanChangeTheirMind() async throws {
        let gate = gate()
        #expect(try await say("remote.hello", to: gate)["state"] as? String == "off")
        world.isWelcome.with { $0 = false }
        let body = ["key": key.publicKey.derRepresentation.base64EncodedString()]
        #expect(try await say("remote.enroll", body, to: gate)["state"] as? String == "refused")
        #expect(try await say("remote.hello", to: gate)["state"] as? String == "off")
        world.isWelcome.with { $0 = true }
        _ = try await say("remote.enroll", body, to: gate)
        // Still there after a restart, but not for another phone.
        let later = self.gate()
        #expect(await later.allows(phone))
        try await later.keepOnly([phone], inUse: phone)
        #expect(await later.allows(phone))
        try await later.keepOnly([], inUse: nil)
        #expect(try await say("remote.hello", to: later)["state"] as? String == "off")
        #expect(await self.gate().allows(phone) == false)
    }

    /// An earlier version had one phone and no list. Nobody has to allow it a second time.
    @Test func theKeyOfTheEarlierVersionStillWorks() async throws {
        struct Earlier: Codable {
            let phone: Fingerprint
            let key: Data
        }
        store.write("remote-key", try JSONEncoder().encode(
            Earlier(phone: phone, key: key.publicKey.derRepresentation)
        ))
        #expect(await gate().allows(phone))
    }

    @Test func eachPhoneHasItsOwnKeyAndOnlyTheOneInUseIsOpen() async throws {
        let other = Fingerprint(publicKey: [77])
        let (gate, nonce) = try await enrolled()
        #expect(await !gate.allows(other))
        let opened = try await say("remote.open", signature(nonce, for: mac, by: key), to: gate)
        let token = try #require(opened["token"] as? String)
        #expect(await gate.admits(token, from: phone, isUse: false))
        #expect(await !gate.admits(token, from: other, isUse: false))
        // Another phone is in use now. This one is still allowed, but not open any more.
        try await gate.keepOnly([phone, other], inUse: other)
        #expect(await gate.allows(phone))
        #expect(await !gate.admits(token, from: phone, isUse: false))
    }

    @Test func readsTheSharedExamplesAsTheSchemasSay() throws {
        for type in ["hello", "open", "command"] {
            #expect(RemoteMessage(json: try example("valid/remote.\(type).json")) != nil, "\(type)")
        }
        // Its key only looks like one, and so it is refused later than by the schema.
        #expect(RemoteMessage(json: try example("valid/remote.enroll.json")) == nil)
        for type in ["hello", "enroll", "open", "command"] {
            #expect(RemoteMessage(json: try example("invalid/remote.\(type).json")) == nil, "\(type)")
        }
    }

    private func example(_ name: String) throws -> Data {
        let root = URL(filePath: #filePath).appending(path: "../../../../../protocol/examples").standardized
        return try Data(contentsOf: root.appending(path: name))
    }
}
