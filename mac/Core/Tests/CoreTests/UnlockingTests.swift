import Foundation
import Testing
@testable import Core

@Suite struct UnlockingTests {
    private func example(_ path: String) throws -> Data {
        let folder = URL(filePath: #filePath).appending(path: "../../../../../protocol/examples").standardized
        return try Data(contentsOf: folder.appending(path: path))
    }

    private func password(_ text: String) throws -> UnlockPassword? {
        UnlockPassword(json: try JSONSerialization.data(withJSONObject: [
            "v": 1, "type": "unlock.ask", "id": "msg_test1", "body": ["password": text]
        ]))
    }

    @Test func understandsTheSharedExamples() throws {
        #expect(UnlockPassword(json: try example("valid/unlock.ask.json"))?.text == "an example, not a password")
        #expect(UnlockPassword(json: try example("invalid/unlock.ask.json")) == nil)
    }

    @Test func takesNothingThatPressesAKey() throws {
        #expect(try password("pä55 wörd ✓")?.text == "pä55 wörd ✓")
        for bad in ["", "a\nb", "a\tb", "a\u{7F}", String(repeating: "a", count: 201)] {
            #expect(try password(bad) == nil)
        }
    }

    @Test func neverShowsUpInALog() throws {
        let password = try #require(try password("secret"))
        var dumped = ""
        dump(password, to: &dumped)
        for text in ["\(password)", String(describing: password), String(reflecting: password), dumped] {
            #expect(!text.contains("secret"))
        }
    }
}
