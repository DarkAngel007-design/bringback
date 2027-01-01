import Crypto
import Foundation
import Testing
@testable import AppModel
@testable import Core

@MainActor private final class FakeInput: MacInput {
    var done: [ControlInput] = []
    var mayPoint = true
    var mayRecord = true
    var questions = 0
    func isAllowed(asks: Bool) -> Bool {
        if asks { questions += 1 }
        return mayPoint
    }
    func perform(_ input: ControlInput) { done.append(input) }
    var looks: [Int] = []
    func look(at display: Int) { looks.append(display) }
    func wake() {}
}

private struct NoScreen: ScreenSource {
    func next() async -> ScreenPart? { nil }
    func close() async {}
}

@MainActor private final class NoControls: MacControls {
    var volume: Int? = 30
    var isKeptAwake = false
    var isLocked = false
    var locks = 0
    func lock() { locks += 1 }
    var isMuted: Bool?
    var battery: RemoteStatus.Battery?
    var mayPress = true
    var pressed: [MediaKey] = []
    func press(_ key: MediaKey) { pressed.append(key) }
    func turnDisplayOff() { locks += 1 }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct ControlModelTests {
    private let live = LivePhone()
    private let input = FakeInput()
    private let controls = NoControls()
    private let phone = PairedPhone(fingerprint: Fingerprint(publicKey: [1]), name: "Pixel 8")
    private let mac = Fingerprint(publicKey: [2])
    private let key = P256.Signing.PrivateKey()

    private func message(_ type: String, _ body: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["v": 1, "type": type, "id": "msg_test1", "body": body])
    }

    private func body(_ reply: LinkReply) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: reply.body) as? [String: Any]
        return try #require(object?["body"] as? [String: Any])
    }

    /// Allowed by the person at the Mac, and opened with a finger on the phone.
    private func open(_ remote: RemoteModel, signing purpose: RemotePurpose = .control) async throws -> [String: Any] {
        let enroll = try message("remote.enroll", ["key": key.publicKey.derRepresentation.base64EncodedString()])
        let asked = Task { [phone, mac] in await remote.gate.answer(enroll, from: phone.fingerprint, mac: mac) }
        // The second time, this key is known, and nobody is asked.
        while remote.asking == nil, !remote.isAllowed { await Task.yield() }
        if remote.asking != nil { remote.answer(true) }
        let nonce = try #require(try body(await asked.value)["nonce"] as? String)
        let signature = try key.signature(for: RemoteGate.proof(purpose, mac: mac, nonce: nonce))
        return try body(await remote.gate.answer(
            message("remote.open", ["nonce": nonce, "signature": signature.derRepresentation.base64EncodedString()]),
            from: phone.fingerprint, mac: mac
        ))
    }

    private func model() -> ControlModel {
        let remote = RemoteModel(
            store: MemoryStore(), purpose: .control, controls: controls, phone: { [phone] in phone }
        )
        let hooks = DisplayModel.Hooks(mayRecord: { [input] in input.mayRecord }, make: { _ in NoScreen() })
        return ControlModel(remote: remote, live: live, input: input, screen: hooks) { [phone] in phone }
    }

    @Test func onlyAnOpenControlMovesThePointer() async throws {
        let model = model()
        let line = live.opened {}
        _ = live.received(.ready(port: 1), on: line, from: "10.0.0.2")
        let guess = String(repeating: "0", count: 64)
        _ = live.received(.input(token: guess, .click), on: line, from: "10.0.0.2")
        let token = try #require(try await open(model.remote)["token"] as? String)
        _ = live.received(.input(token: guess, .click), on: line, from: "10.0.0.2")
        _ = live.received(.input(token: token, .move(across: 3, down: 4)), on: line, from: "10.0.0.2")
        _ = live.received(.input(token: token, .text("ü")), on: line, from: "10.0.0.2")
        while input.done.count < 2 { await Task.yield() }
        #expect(input.done == [.move(across: 3, down: 4), .text("ü")])

        // Nothing stays pressed when the phone is gone.
        live.closed(line)
        while input.done.count < 3 { await Task.yield() }
        #expect(input.done.last == .release)
    }

    /// The page on the phone may close in the middle of a drag, for example because somebody calls.
    @Test func nothingStaysPressedOnceTheControlIsClosed() async throws {
        let model = model()
        let line = live.opened {}
        _ = live.received(.ready(port: 1), on: line, from: "10.0.0.2")
        let token = try #require(try await open(model.remote)["token"] as? String)
        _ = live.received(.input(token: token, .press), on: line, from: "10.0.0.2")
        while input.done.isEmpty { await Task.yield() }
        let close = try message("remote.command", ["token": token, "action": "close"])
        _ = await model.remote.gate.answer(close, from: phone.fingerprint, mac: mac)
        #expect(input.done == [.press, .release])
    }

    @Test func onlyAnOpenControlHearsThatTheMacHasLocked() async throws {
        let model = model()
        let said = Locked([String]())
        let line = live.opened(hangUp: {}, say: { text in said.with { $0.append(text) } })
        _ = live.received(.ready(port: 1), on: line, from: "10.0.0.2")
        model.lockChanged(isLocked: true, isCovered: false)
        #expect(said.with { $0 }.isEmpty)
        _ = try await open(model.remote)
        model.lockChanged(isLocked: true, isCovered: true)
        let text = try #require(said.with { $0 }.first)
        #expect(text.contains("control.state") && text.contains("\"locked\":true") && text.contains("\"curtain\":true"))
    }

    /// The person may be away, so what is missing is only noted down for when they are back.
    @Test func saysWhatMacOSDoesNotAllowInsteadOfAsking() async {
        let model = model()
        let request = DisplayRequest(width: 2400, height: 2400, isLow: false)
        input.mayRecord = false
        for _ in 0..<3 { #expect(await model.screen(request) == nil) }
        #expect(model.problem == .mayNotRecord)
        input.mayRecord = true
        input.mayPoint = false
        #expect(await model.screen(request) != nil && model.problem == .mayNotPoint)
        input.mayPoint = true
        model.refreshPermissions()
        #expect(model.problem == nil && input.questions == 0)
        #expect(await model.screen(request) != nil && model.problem == nil && input.questions == 0)
    }

    /// Otherwise the pointer would move on another display than the one the phone shows.
    @Test func thePointerFollowsToTheDisplayThatIsShown() async {
        let model = model()
        var request = DisplayRequest(width: 2400, height: 2400, isLow: false)
        _ = await model.screen(request)
        request.number = 1
        _ = await model.screen(request)
        input.mayRecord = false
        request.number = 2
        _ = await model.screen(request)
        #expect(input.looks == [0, 1])
    }

    @Test func itsKeyDoesNotOpenTheRemoteAndObeysNothingElse() async throws {
        let model = model()
        #expect(try await open(model.remote, signing: .remote)["state"] as? String == "ready")
        let token = try #require(try await open(model.remote)["token"] as? String)
        let reply = await model.remote.gate.answer(
            try message("remote.command", ["token": token, "action": "lock"]), from: phone.fingerprint, mac: mac
        )
        #expect(try body(reply)["state"] as? String == "open" && controls.locks == 0)
        for action in ["play", "display_off"] {
            let sent = try message("remote.command", ["token": token, "action": action])
            _ = await model.remote.gate.answer(sent, from: phone.fingerprint, mac: mac)
        }
        #expect(controls.pressed.isEmpty && controls.locks == 0)
    }

    @Test func aSnipNeedsMacOSToAllowIt() async {
        let model = model()
        let wanted = SnipRequest(display: 1)
        #expect(await model.snip(wanted) == false)
        var taken: [SnipRequest] = []
        model.onSnip = { taken.append($0) }
        #expect(await model.snip(wanted) && taken == [wanted])
        input.mayRecord = false
        #expect(await model.snip(wanted) == false && taken.count == 1 && model.problem == .mayNotRecord)
        input.mayRecord = true
        model.onSnip = { _ in throw CancellationError() }
        #expect(await model.snip(wanted) == false)
    }

    @Test(arguments: [
        (["do": "move", "x": 12.5, "y": -3], ControlInput.move(across: 12.5, down: -3)),
        (["do": "at", "x": 0.5, "y": 1], .place(across: 0.5, down: 1)),
        (["do": "at", "x": 0.5, "y": 1.1], nil), (["do": "move", "x": 1], nil),
        (["do": "click", "x": 1, "y": 1], nil), (["do": "key", "key": "escape"], .key(.escape)),
        (["do": "text", "text": "c", "with": ["command", "shift"]], .holding([.command, .shift], .text("c"))),
        (["do": "key", "key": "f5", "with": ["control"]], .holding([.control], .key(.f5))),
        (["do": "move", "x": 1, "y": 1, "with": ["command"]], nil), (["do": "click", "with": ["fn"]], nil),
        (["do": "click", "with": [String]()], nil), (["do": "click", "with": ["shift", "shift"]], nil),
        (["do": "gesture", "gesture": "next_space"], .gesture(.nextSpace)), (["do": "gesture"], nil),
        (["do": "key", "key": "power"], nil), (["do": "text", "text": ""], nil), (["do": "run"], nil)
    ] as [([String: any Sendable], ControlInput?)])
    func refusesWhatDoesNotBelong(_ what: [String: any Sendable], _ expected: ControlInput?) throws {
        let token = String(repeating: "0f", count: 32)
        let read = LiveMessage(json: try message("control.input", what.merging(["token": token]) { $1 }))
        #expect(read == expected.map { .input(token: token, $0) })
    }
}
