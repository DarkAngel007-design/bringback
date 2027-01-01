import Foundation
import Testing
@testable import Core

struct SurfaceControlTests {
    @Test func siteAndTimeMustMatch() throws {
        let step = try #require(SurfaceControl(args: [
            "target": "inbox.example.org", "operation": "schedule",
            "label": "Schedule send", "value": "2030-02-12T10:00"
        ]))
        #expect(step.matches(app: "Safari", site: URL(string: "https://inbox.example.org/draft")))
        #expect(!step.matches(app: "Safari", site: URL(string: "https://inbox.example.org.example.com/")))
        #expect(!step.matches(app: "Safari", site: URL(string: "http://inbox.example.org/")))
        #expect(step.verifies(["date": "2030-02-12", "time": "10:00"], at: .distantPast))
        #expect(!step.verifies(["date": "2030-02-12", "time": "10:01"], at: .distantPast))
        #expect(!step.verifies(["date": "2030-02-12", "time": "10:00"], at: .distantFuture))
        #expect(!step.verifies([:], at: .distantPast))
        #expect([DeviceStep.quick(.mac(.surface(step)))].needsYes(after: nil))
    }

    @Test func nativeControlsAndImmediateSend() throws {
        let step = try #require(SurfaceControl(args: ["target": "Mail", "operation": "press", "label": "Compose"]))
        #expect(step.matches(app: "Mail", site: nil))
        #expect(!step.matches(app: "Messages", site: nil))
        for operation in ["press", "schedule"] {
            #expect(SurfaceControl(args: ["target": "Mail", "operation": operation, "label": "Send",
                                          "value": operation == "press" ? "" : "2030-01-01T10:00"]) == nil)
        }
    }
}

extension SurfaceControlTests {
    @Test func sameHostWithDifferentAuthorityIsRefused() throws {
        let step = try #require(SurfaceControl(args: [
            "target": "fixture.example.org", "operation": "focus", "label": "Search"
        ]))
        for authority in ["fixture.example.org:8443", "user@fixture.example.org", "fixture.example.org.invalid"] {
            let site = try #require(URL(string: "https://\(authority)/"))
            #expect(!step.matches(app: "Safari", site: site))
        }
    }
}
