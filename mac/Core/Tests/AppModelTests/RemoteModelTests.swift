import Crypto
import Foundation
import Testing
@testable import AppModel
@testable import Core

@MainActor private final class FakeControls: MacControls {
    var volume: Int? = 40
    var isKeptAwake = false
    var isLocked = false
    var locks = 0

    func lock() { locks += 1 }
    var isMuted: Bool? = false
    var battery: RemoteStatus.Battery? = .init(level: 82, isCharging: true)
    var mayPress = true
    var pressed: [MediaKey] = []
    var isDisplayOff = false
    func press(_ key: MediaKey) { pressed.append(key) }
    func turnDisplayOff() { isDisplayOff = true }
}

@MainActor @Suite struct RemoteModelTests {
    private let controls = FakeControls()
    private let phone = PairedPhone(fingerprint: Fingerprint(publicKey: [1]), name: "Pixel 8")

    @Test func nobodyAnsweringMeansNo() async throws {
        let model = RemoteModel(
            store: MemoryStore(), controls: controls, phone: { [phone] in phone }, waits: .milliseconds(50)
        )
        let key = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEaxfR8uEsQkf4vOblY6RA8ncDfYEt6zOg9KE5Rdi"
            + "YwpZP40Li/hp/m47n60p8D54WK84zV2sxXs7LtkBoN79R9Q=="
        let message: [String: Any] = ["v": 1, "type": "remote.enroll", "id": "msg_01HZR", "body": ["key": key]]
        let reply = await model.gate.answer(
            try JSONSerialization.data(withJSONObject: message), from: phone.fingerprint, mac: phone.fingerprint
        )
        #expect(String(bytes: reply.body, encoding: .utf8)?.contains("refused") == true)
        #expect(model.asking == nil && !model.isAllowed)
    }

    @Test func theQuickControlsDoWhatTheySay() async throws {
        let model = RemoteModel(store: MemoryStore(), controls: controls, phone: { [phone] in phone })
        let key = P256.Signing.PrivateKey()
        func say(_ type: String, _ body: [String: Any]) async throws -> [String: Any] {
            let message: [String: Any] = ["v": 1, "type": type, "id": "msg_01HZR", "body": body]
            let reply = await model.gate.answer(
                try JSONSerialization.data(withJSONObject: message), from: phone.fingerprint, mac: phone.fingerprint,
                knowsQuick: true
            )
            let object = try JSONSerialization.jsonObject(with: reply.body) as? [String: Any]
            return try #require(object?["body"] as? [String: Any])
        }
        Task {
            while model.asking == nil { await Task.yield() }
            model.answer(true)
        }
        let enrolled = try await say("remote.enroll", ["key": key.publicKey.derRepresentation.base64EncodedString()])
        let nonce = try #require(enrolled["nonce"] as? String)
        let signature = try key.signature(for: RemoteGate.proof(mac: phone.fingerprint, nonce: nonce))
        let opened = try await say("remote.open", [
            "nonce": nonce, "signature": signature.derRepresentation.base64EncodedString()
        ])
        let token = try #require(opened["token"] as? String)
        #expect(try await say("remote.command", ["token": token, "action": "mute_on"])["muted"] as? Bool == true)
        _ = try await say("remote.command", ["token": token, "action": "next"])
        _ = try await say("remote.command", ["token": token, "action": "display_off"])
        #expect(controls.isMuted == true && controls.pressed == [.next] && controls.isDisplayOff)
        // macOS would swallow the key, so nobody may believe that it was pressed.
        controls.mayPress = false
        let refused = try await say("remote.command", ["token": token, "action": "play"])
        #expect(refused["media"] as? String == "not_allowed" && controls.pressed == [.next])
    }

    @Test func turningItOffLetsTheMacSleep() {
        let model = RemoteModel(store: MemoryStore(), controls: controls, phone: { nil })
        model.stayAwake(true)
        #expect(controls.isKeptAwake && model.isKeptAwake)
        model.turnOff()
        #expect(!controls.isKeptAwake && !model.isKeptAwake)
    }
}
