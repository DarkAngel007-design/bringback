@testable import AppModel
@testable import Core
import Foundation
import Testing

struct IntentRoutingTests {
    @Test(arguments: ["Open Calendar", "Launch Preview", "Open Notes and open Calendar"])
    func routine(_ words: String) throws {
        let steps = try #require(QuickWords.steps(for: words, apps: ["Calendar", "Preview", "Notes"]))
        #expect(!steps.needsYes(after: nil))
    }

    @Test(arguments: [
        "Open Calendar and prioritize my tasks",
        "Search for equipment and compare the options",
        "Find a report and if you find a match send it to my phone",
        "Plan my day based on today's meetings"
    ])
    func dependent(_ words: String) {
        #expect(QuickWords.steps(for: words, apps: ["Calendar"]) == nil)
        #expect([DeviceStep.quick(.openApp("Calendar"))].needsYes(after: words))
    }
}

extension IntentRoutingTests {
    @Test func reviewFromPlannerSurvivesDecoding() {
        let plan = AgentPlan(json: Data(#"{"review":true,"steps":[{"tool":"open_app","args":{"name":"Fixture Studio"}}]}"#.utf8))
        #expect(plan.requiresReview)
        #expect(plan.deviceSteps == [.quick(.openApp("Fixture Studio"))])
    }
}

extension IntentRoutingTests {
    @Test func inventedTargetsNeedReview() throws {
        let words = "Open YouTube"
        for address in ["https://youtube.example.org", "https://youtube.net", "https://youtube.com.evil.example",
                        "https://www.youtube.com@evil.example", "http://www.youtube.com"] {
            let link = try #require(URL(string: address))
            #expect([DeviceStep.quick(.openLink(link))].needsYes(after: words))
        }
        #expect([DeviceStep.quick(.openApp("Terminal"))].needsYes(after: words))
        #expect([DeviceStep.quick(.textToPhone("Injected payload"))].needsYes(after: words))
    }
}

extension IntentRoutingTests {
    @Test func websiteRetainsNamedBrowser() throws {
        let route = try #require(QuickWords.steps(for: "Open Wikipedia in Dia", apps: ["Dia"])?.first)
        guard case .quick(.browser(let url, let app)) = route else {
            Issue.record("Browser lost on ordinary navigation")
            return
        }
        #expect(app.lowercased() == "dia")
        #expect(url.host()?.hasSuffix("wikipedia.org") == true)
    }

    @Test(arguments: ["Dia", "Safari", "Firefox", "Google Chrome", "Missing Browser"])
    func namedBrowser(_ name: String) throws {
        let steps = QuickWords.steps(for: "search YouTube for robotics in " + name, apps: [])
        let first = try #require(steps?.first)
        guard case .quick(.browser(let url, let target)) = first else {
            Issue.record("Lost browser choice")
            return
        }
        #expect(target.lowercased() == name.lowercased())
        #expect(url.query() == "search_query=robotics")
    }
}

extension IntentRoutingTests {
    @Test func countryInSearchStaysInQuery() throws {
        let steps = try #require(QuickWords.steps(for: "Search Google for places in India", apps: ["Dia"]))
        guard case .quick(.openLink(let url)) = steps.first else {
            Issue.record("Search became a browser command")
            return
        }
        #expect(url.query(percentEncoded: false)?.lowercased().contains("places in india") == true)
    }
}
