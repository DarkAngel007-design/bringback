import Foundation
import Testing
@testable import Core

@Suite struct DeskTests {
    private func example(_ path: String) throws -> Data {
        let folder = URL(filePath: #filePath).appending(path: "../../../../../protocol/examples").standardized
        return try Data(contentsOf: folder.appending(path: path))
    }

    private func message(_ type: String, _ body: [String: Any]) throws -> DeskMessage? {
        DeskMessage(json: try JSONSerialization.data(withJSONObject: [
            "v": 1, "type": type, "id": "msg_test1", "body": body
        ]))
    }

    @Test func understandsTheSharedExamples() throws {
        #expect(DeskMessage(json: try example("valid/desk.ask.json")) == .menus)
        #expect(DeskMessage(json: try example("valid/desk.do.json")) == .choose(path: [1, 3], title: "Save…"))
        #expect(DeskMessage(json: try example("invalid/desk.ask.json")) == nil)
        #expect(DeskMessage(json: try example("invalid/desk.do.json")) == nil)
    }

    @Test func writesWhatTheSchemaWants() throws {
        let object = try JSONSerialization.jsonObject(with: example("valid/desk.state.json")) as? [String: Any]
        let body = try JSONSerialization.data(withJSONObject: try #require(object?["body"]))
        let new = DeskState.Item(title: "New Note", path: [2, 0], enabled: true, keys: "⌘N")
        let state = DeskState(app: "Notes", menus: [.init(title: "File", path: [2], enabled: true, items: [new])])
        #expect(try JSONDecoder().decode(DeskState.self, from: body) == state)
        // What is not known is left out, and not null.
        let written = try #require(String(bytes: JSONEncoder().encode(state), encoding: .utf8))
        #expect(!written.contains("null") && !written.contains("apps"))
    }

    @Test func refusesWhatDoesNotBelong() throws {
        #expect(try message("desk.do", ["app": 5]) == .open(app: 5))
        #expect(try message("desk.do", ["app": 5, "title": "Quit"]) == nil)
        #expect(try message("desk.do", ["path": [1]]) == nil)
        #expect(try message("desk.do", ["path": [Int](), "title": "Quit"]) == nil)
        #expect(try message("desk.do", ["path": [-1], "title": "Quit"]) == nil)
        #expect(try message("desk.ask", ["want": "apps", "app": 1]) == nil)
    }
}
