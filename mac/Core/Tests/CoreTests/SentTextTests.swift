import Foundation
import Testing
@testable import Core

@Suite struct SentTextTests {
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
        #expect(LiveMessage(json: try example("valid/drag.end.json")) == .dragEnded(id: "drag_7Hk2", dropped: true))
    }

    private func json(_ text: String, open: Any = false) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "v": 1, "type": "text.send", "id": "msg_01HZT", "body": ["text": text, "open": open]
        ])
    }

    @Test func theSharedExamplesAreReadAsTheSchemaSays() throws {
        let good = try #require(SentText(json: try example("valid/text.send.json")))
        #expect(good.opens)
        #expect(good.link?.host() == "example.com")
        #expect(SentText(json: try example("invalid/text.send.json")) == nil)
        #expect(SentText(json: try good.message()) == good)
    }

    /// Anything else could start another app on this Mac.
    @Test(arguments: [
        "file:///etc/passwd", "javascript:alert(1)", "tel:123", "https://", "https://a b", "example.com",
        "x https://a.b"
    ])
    func onlyWebLinksOpen(text: String) throws {
        #expect(SentText(json: try json(text, open: true)) == nil)
        #expect(SentText(text, opens: true)?.opens == false)
        #expect(SentText(json: try json(text)) != nil)
    }

    @Test func emptyAndEndlessTextIsRefused() throws {
        #expect(SentText("") == nil)
        #expect(SentText(String(repeating: "ü", count: SentText.longest)) != nil)
        #expect(SentText(String(repeating: "ü", count: SentText.longest + 1)) == nil)
        #expect(SentText(json: try json("a", open: 1)) == nil)
    }

    @Test func codesAreRecognised() {
        for code in ["482913", "482 913", " 4829\n", "G-482913", "AB12CD34"] {
            #expect(SentText(code)?.isCode == true, "\(code)")
        }
        for text in ["hello", "abc1", "123", "+44 20 7946 0958", "Room 1204", "https://a.b/1234"] {
            #expect(SentText(text)?.isCode == false, "\(text)")
        }
    }
}
