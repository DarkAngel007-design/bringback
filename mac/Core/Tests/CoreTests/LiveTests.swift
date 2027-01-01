@testable import Core
import Foundation
import Testing

@Suite(.timeLimit(.minutes(1))) struct LiveTests {
    private let examples = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../protocol/examples").standardizedFileURL

    private func example(_ name: String) throws -> Data { try Data(contentsOf: examples.appending(path: name)) }

    @Test func readsTheSharedExamples() throws {
        #expect(LiveMessage(json: try example("valid/phone.ready.json")) == .ready(port: 49731))
        guard case .dragStarted(let drag) = LiveMessage(json: try example("valid/drag.start.json")) else {
            Issue.record("Could not read drag.start")
            return
        }
        #expect(drag.name == "beach.jpg" && drag.count == 1 && drag.preview?.count == 10)
        #expect(LiveMessage(json: try example("valid/drag.move.json"))
            == .dragMoved(id: "drag_7Hk2", across: 0.42, out: 0.8))
        #expect(LiveMessage(json: try example("valid/pair.end.json")) == .unpaired)
        #expect(LiveMessage(json: try example("valid/phone.battery.json"))
            == .battery(PhoneBattery(level: 82, isCharging: true)))
        #expect(LiveMessage(json: try example("valid/drag.end.json")) == .dragEnded(id: "drag_7Hk2", dropped: true))
    }

    @Test(arguments: ["phone.ready", "drag.start", "drag.move", "drag.end", "pair.end", "phone.battery"])
    func refusesTheInvalidExamples(type: String) throws {
        #expect(LiveMessage(json: try example("invalid/\(type).json")) == nil)
    }

    @Test(arguments: [
        #"{"v":1,"type":"phone.ready","id":"msg_01HZX","body":{"port":true}}"#,
        #"{"v":1,"type":"phone.ready","id":"msg_01HZX","body":{"port":80.5}}"#,
        #"{"v":2,"type":"phone.ready","id":"msg_01HZX","body":{"port":80}}"#,
        #"{"v":1,"type":"phone.ready","id":"msg_01HZX","body":{"port":80,"host":"10.0.0.1"}}"#,
        #"{"v":1,"type":"drag.end","id":"msg_01HZX","body":{"drag_id":"drag_7Hk2","dropped":1}}"#,
        #"{"v":1,"type":"drag.start","id":"msg_01HZX","body":{"drag_id":"drag_7Hk2","name":"../x","count":1}}"#,
        #"{"v":1,"type":"phone.battery","id":"msg_01HZX","body":{"level":-1,"charging":true}}"#,
        #"{"v":1,"type":"phone.battery","id":"msg_01HZX","body":{"level":50,"charging":1}}"#,
        #"{"v":1,"type":"phone.battery","id":"msg_01HZX","body":{"level":50}}"#,
        "nonsense"
    ])
    func refusesWhatNoSchemaAllows(text: String) {
        #expect(LiveMessage(json: Data(text.utf8)) == nil)
    }

    @Test func theNewestLineCounts() {
        let phone = LivePhone()
        let hungUp = Locked(0)
        let first = phone.opened { hungUp.with { $0 += 1 } }
        // Nothing counts before the phone has said where it is.
        #expect(!phone.received(.dragEnded(id: "drag_1234", dropped: true), on: first, from: "10.0.0.2"))
        #expect(phone.received(.ready(port: 1000), on: first, from: "10.0.0.2"))
        #expect(phone.address == PhoneAddress(host: "10.0.0.2", port: 1000))

        let second = phone.opened {}
        #expect(hungUp.with { $0 } == 1)
        #expect(phone.address == nil)
        #expect(phone.received(.ready(port: 2000), on: second, from: "10.0.0.3"))
        // The older line breaks late, and must not take the newer one with it.
        #expect(!phone.received(.ready(port: 1000), on: first, from: "10.0.0.2"))
        phone.closed(first)
        #expect(phone.address == PhoneAddress(host: "10.0.0.3", port: 2000))

        phone.closed(second)
        #expect(phone.address == nil)
        #expect(phone.lastAddress == PhoneAddress(host: "10.0.0.3", port: 2000))
        phone.forget()
        #expect(phone.lastAddress == nil)
    }
}
