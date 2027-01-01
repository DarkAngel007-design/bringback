import AppModel
@testable import Core
import Foundation
import Testing

@MainActor @Suite(.timeLimit(.minutes(1))) struct PresenceModelTests {
    private let mac: DeviceIdentity
    private let phone: DeviceIdentity
    private let live = LivePhone()

    init() throws {
        mac = try .generate()
        phone = try .generate()
    }

    private func model(pauses: [Duration] = [.seconds(60)], linger: Duration = .seconds(60)) -> PresenceModel {
        let saved = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        return PresenceModel(live: live, pair: { [mac] in (mac, saved) }, pauses: pauses, linger: linger)
    }

    private func wait(until isRight: () -> Bool) async throws {
        while !isRight() { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func followsAFingerUntilItLetsGo() async throws {
        let model = model(linger: .milliseconds(200))
        let line = live.opened {}
        let say = { [live] (message: LiveMessage) in _ = live.received(message, on: line, from: "127.0.0.1") }
        say(.ready(port: 1))
        try await wait { model.isHere }
        let drag = Drag(id: "drag_1", name: "beach.jpg", count: 1, preview: nil)
        say(.dragStarted(drag))
        say(.dragMoved(id: "drag_1", across: 0.2, out: 0.6))
        try await wait { model.slide?.out == 0.6 }
        say(.dragMoved(id: "drag_other", across: 0.9, out: 0.9))
        say(.dragEnded(id: "drag_1", dropped: false))
        try await wait { model.slide == nil }

        say(.dragStarted(drag))
        say(.dragEnded(id: "drag_1", dropped: true))
        try await wait { model.slide?.isDropped == true }
        try await wait { model.slide == nil }
    }

    @Test func nothingStaysWhenThePhoneLeaves() async throws {
        let model = model()
        let line = live.opened {}
        _ = live.received(.ready(port: 1), on: line, from: "127.0.0.1")
        _ = live.received(
            .dragStarted(Drag(id: "drag_1", name: "a", count: 1, preview: nil)), on: line, from: "127.0.0.1"
        )
        try await wait { model.slide != nil }
        live.closed(line)
        try await wait { !model.isHere && model.slide == nil }
    }

    /// An earlier Mac hangs up on a phone that says something new, so the phone waits until it is asked.
    @Test func asksHowFullThePhoneIs() async throws {
        let model = model()
        let said = Locked<[String]>([])
        let line = live.opened {} say: { text in said.with { $0.append(text) } }
        _ = live.received(.ready(port: 1), on: line, from: "127.0.0.1")
        try await wait { said.with { $0.contains { $0.contains("battery.ask") } } }
        #expect(model.battery == nil)

        _ = live.received(.battery(PhoneBattery(level: 64, isCharging: false)), on: line, from: "127.0.0.1")
        try await wait { model.battery?.now == PhoneBattery(level: 64, isCharging: false) }
        _ = live.received(.battery(PhoneBattery(level: 65, isCharging: true)), on: line, from: "127.0.0.1")
        try await wait { model.battery?.now == PhoneBattery(level: 65, isCharging: true) }
    }

    @Test func remembersHowFullThePhoneWas() async throws {
        var inUse = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        let model = PresenceModel(live: live, pair: { [mac] in (mac, inUse) }, pauses: [.seconds(60)])
        model.phoneChanged()
        let line = live.opened {}
        _ = live.received(.ready(port: 1), on: line, from: "127.0.0.1")
        _ = live.received(.battery(PhoneBattery(level: 64, isCharging: false)), on: line, from: "127.0.0.1")
        try await wait { model.battery != nil }
        live.closed(line)
        try await wait { !model.isHere }
        #expect(model.battery?.now.level == 64)

        // Something else about this phone has changed.
        model.phoneChanged(saved: [inUse.fingerprint])
        #expect(model.battery?.now.level == 64)
        // That was the battery of the other one.
        inUse = PairedPhone(fingerprint: mac.fingerprint, name: "Galaxy")
        model.phoneChanged(saved: [phone.fingerprint, mac.fingerprint])
        #expect(model.battery == nil)
    }

    /// After the Mac got a new address, only it can tell the phone.
    @Test func callsAPhoneThatIsGone() async throws {
        let calls = Locked(0)
        let server = LinkServer(
            identity: phone, limits: .init(), log: { _ in }, isTrusted: { [mac] in $0 == mac.fingerprint },
            handler: { request in
                if request.path == "/v1/hello" { calls.with { $0 += 1 } }
                return LinkReply(status: 200, json: ["v": 1])
            }
        )
        let port = try await server.start()
        let model = model(pauses: [.milliseconds(20)])
        let line = live.opened {}
        _ = live.received(.ready(port: port), on: line, from: "127.0.0.1")
        try await wait { model.isHere }
        live.closed(line)
        try await wait { calls.with { $0 } >= 2 }
        try await server.stop()
    }

    /// Unpairing on one device counts for both.
    @Test func bothSidesUnpairTogether() async throws {
        let told = Locked(0)
        let server = LinkServer(
            identity: phone, limits: .init(), log: { _ in }, isTrusted: { [mac] in $0 == mac.fingerprint },
            handler: { request in
                let body = await request.body.message() ?? Data()
                if request.path == "/v1/unpair", LiveMessage(json: body) == .unpaired { told.with { $0 += 1 } }
                return LinkReply(status: 200)
            }
        )
        let port = try await server.start()
        var paired: PairedPhone? = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        var hasLeft = false
        let model = PresenceModel(
            live: live,
            pair: { [mac] in paired.map { (mac, $0) } },
            pauses: [.seconds(60)],
            phoneLeft: { hasLeft = true }
        )
        model.phoneChanged()
        let line = live.opened {}
        _ = live.received(.ready(port: port), on: line, from: "127.0.0.1")

        // Unpaired on the phone: we follow, and do not tell it what it knows.
        _ = live.received(.unpaired, on: line, from: "127.0.0.1")
        try await wait { hasLeft }
        paired = nil
        model.phoneChanged()

        // Paired again, and then unpaired here: the phone hears of it.
        paired = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        model.phoneChanged()
        let next = live.opened {}
        _ = live.received(.ready(port: port), on: next, from: "127.0.0.1")
        #expect(told.with { $0 } == 0)
        paired = nil
        model.phoneChanged()
        try await wait { told.with { $0 } == 1 }
        try await server.stop()
    }

    /// The phone was out of reach when the person unpaired here, and comes back a moment later.
    @Test func thePhoneHearsOfItWhenItIsBack() async throws {
        let told = Locked(0)
        let server = LinkServer(
            identity: phone, limits: LinkServer.Limits(), log: { _ in }, isTrusted: { [mac] in $0 == mac.fingerprint },
            handler: { request in
                if request.path == "/v1/unpair" { told.with { $0 += 1 } }
                return LinkReply(status: 200)
            }
        )
        let port = try await server.start()
        try await server.stop()
        var paired: PairedPhone? = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        let model = PresenceModel(
            live: live, pair: { [mac] in paired.map { (mac, $0) } },
            goodbyePauses: Array(repeating: .milliseconds(50), count: 100)
        )
        model.phoneChanged()
        let line = live.opened {}
        _ = live.received(.ready(port: port), on: line, from: "127.0.0.1")
        live.closed(line)
        paired = nil
        model.phoneChanged()
        try await Task.sleep(for: .milliseconds(200))
        _ = try await server.start(port: port)
        try await wait { told.with { $0 } == 1 }
        try await server.stop()
    }

    @Test func theOpenLineIsFoundWithoutSearching() async throws {
        struct Nobody: PhoneFinder {
            func look(for phone: Fingerprint) -> AsyncStream<PhoneSighting> { AsyncStream { $0.yield(.lost) } }
        }
        let line = live.opened {}
        _ = live.received(.ready(port: 77), on: line, from: "10.0.0.9")
        for await sighting in LiveFinder(live: live, search: Nobody()).look(for: phone.fingerprint) {
            guard case .found(let address) = sighting else { continue }
            #expect(address == PhoneAddress(host: "10.0.0.9", port: 77))
            break
        }
    }
}
