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

    @Test func turningItOffLetsTheMacSleep() {
        let model = RemoteModel(store: MemoryStore(), controls: controls, phone: { nil })
        model.stayAwake(true)
        #expect(controls.isKeptAwake && model.isKeptAwake)
        model.turnOff()
        #expect(!controls.isKeptAwake && !model.isKeptAwake)
    }
}
