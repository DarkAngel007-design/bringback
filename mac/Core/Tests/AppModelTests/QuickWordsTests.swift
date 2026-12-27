@testable import AppModel
@testable import Core
import Foundation
import Testing

@Suite struct WakeNameTests {
    @Test(arguments: [
        ("Hey, bring back.", ""), ("Hey bring back, put the receipt on my phone.", "put the receipt on my phone."),
        (" Okay, bring back open Spotify", "open Spotify"), ("Hey Bringback, lock the Mac", "lock the Mac"),
        ("He agreed. Hey, bring back, open Safari.", "open Safari."),
        ("Hey bring back, open Mail. Hey, bring back, open Notes.", "open Notes.")
    ])
    func theNameIsFound(text: String, words: String) { #expect(WakeName.words(in: text) == words) }

    @Test(arguments: [
        "Please bring back the book tomorrow and open Spotify.", "We should bring back the old design.", "Hey",
        "Bring back the old design.", "They, bring back", "Hey, bring backup", "I said okay bring back the car", ""
    ])
    func otherWordsAreNotTheName(text: String) { #expect(WakeName.words(in: text) == nil) }
}

@Suite struct QuickWordsTests {
    private static let apps = [
        "GitHub Desktop", "Mail", "Microsoft Excel", "Microsoft Word", "Notes", "Spotify", "System Settings", "WhatsApp"
    ]

    @Test(arguments: [
        ("Open Spotify.", "Spotify"), ("open what's app", "WhatsApp"), ("Please launch Word", "Microsoft Word"),
        ("Can you open the Notes app, please?", "Notes"), ("start up settings", "System Settings")
    ])
    func appsAreFound(words: String, app: String) {
        #expect(QuickWords.steps(for: words, apps: Self.apps) == [.quick(.openApp(app))])
    }

    @Test(arguments: [
        ("Open YouTube.", "https://www.youtube.com"), ("open example.org", "https://example.org"),
        ("open the GitHub", "https://github.com")
    ])
    func sitesAreFound(words: String, link: String) {
        let apps = Self.apps.filter { $0 != "GitHub Desktop" }
        #expect(QuickWords.steps(for: words, apps: apps) == URL(string: link).map { [.quick(.openLink($0))] })
    }

    @Test func severalClearThingsAreDoneInOrder() {
        let actions = QuickWords.steps(for: "Open Spotify, open Mail and then lock the Mac.", apps: Self.apps)
        #expect(actions == nil, "a comma alone is not clear enough")
        #expect(
            QuickWords.steps(for: "Open Spotify, and then lock the Mac.", apps: Self.apps)
                == [.quick(.openApp("Spotify")), .quick(.lockMac)]
        )
    }

    @Test(arguments: [
        ("Put the fee receipt on my phone.", "fee receipt", true), ("send my resume to the phone", "my resume", true),
        ("Open the fee receipt", "fee receipt", false), ("open report.pdf", "report.pdf", false)
    ])
    func filesAreFound(words: String, name: String, goesToPhone: Bool) {
        let mine = QuickWords.steps(for: words, apps: Self.apps)
        #expect(mine?.last == (goesToPhone ? .fileToPhone("f1") : .openFile("f1")))
        guard case .find(_, let found) = mine?.first else { return #expect(Bool(false)) }
        #expect(FileWords.split(found) == FileWords.split(name))
    }

    @Test(arguments: ["Lock the Mac.", "lock my screen", "Please lock this computer"])
    func lockingIsFound(words: String) { #expect(QuickWords.steps(for: words, apps: []) == [.quick(.lockMac)]) }

    @Test(arguments: [
        "Open Spotify and send it to Bob", "open", "put the word milk on my phone", "send this to my phone",
        "put Spotify on my phone and call Bob",
        "don't open Spotify", "lock the door", "Spotify", ""
    ])
    func everythingElseGoesToTheModel(words: String) {
        #expect(QuickWords.steps(for: words, apps: Self.apps) == nil)
    }
}

@Suite struct DeviceStepTests {
    private func steps(_ steps: String...) -> [DeviceStep]? {
        AgentPlan(json: Data("{\"steps\":[\(steps.joined(separator: ","))]}".utf8)).deviceSteps
    }

    private static let find = #"{"id":"s1","tool":"find_file","args":{"words":"rent"}}"#
    private static let lock = #"{"tool":"lock_mac","args":{}}"#

    @Test(arguments: [
        #"{"tool":"calendar_on_phone","args":{}}"#, #"{"tool":"new_tool","args":{}}"#, #"{"args":{"name":"Mail"}}"#,
        #"{"tool":"open_link","args":{"url":"file:///etc/passwd"}}"#, #"{"tool":"open_app","args":{}}"#,
        #"{"tool":"open_link","args":{"url":"javascript:alert(1)"}}"#,
        #"{"tool":"open_file","inputs":["/etc/passwd"],"args":{}}"#, #"{"tool":"file_to_phone","args":{}}"#
    ])
    func whatIsUnknownOrNotAllowedIsNoStep(step: String) {
        #expect(steps(step) == nil)
        #expect(steps(Self.lock, step) == nil)
    }

    @Test func onlyWhatMattersNeedsAYes() {
        #expect(steps(Self.lock)?.needsYes(after: "") == false)
        #expect(steps(Self.find, #"{"tool":"open_file","inputs":["s1"],"args":{}}"#)?.needsYes(after: "") == false)
        #expect(steps(Self.find, #"{"tool":"file_to_phone","inputs":["s1"],"args":{}}"#)?.needsYes(after: "") == true)
        #expect(Array(repeating: DeviceStep.quick(.lockMac), count: 6).needsYes(after: nil))
        #expect(steps() == nil)
    }

    /// Qwen once made up "https://spoti.fi/lecture4".
    @Test(arguments: [
        ("https://www.youtube.com", "open youtube and lock the Mac", false),
        ("https://en.wikipedia.org/wiki/Cat", "bring up Wikipedia", false),
        ("https://github.com", "get git hub dot com up", false), ("https://www.bbc.co.uk", "show me the BBC", false),
        ("https://spoti.fi/lecture4", "opn spotfy n the slids frm lectur 4", true),
        ("https://evil.example.com", "open the lecture", true), ("https://x.com", "open an example", true)
    ])
    func aPageThatNobodyNamedNeedsAYes(link: String, words: String, needsYes: Bool) throws {
        let steps = [DeviceStep.quick(.openLink(try #require(URL(string: link))))]
        #expect(steps.needsYes(after: words) == needsYes)
        #expect(!steps.needsYes(after: nil))
    }

    @Test(arguments: [
        ("Lock the Mac at 11 tonight", true), ("lock it in ten minutes", true), ("lock it when I leave", true),
        ("I'm leaving, lock the Mac", false), ("lock it, but open Spotify first", false)
    ])
    func whatIsForLaterNeedsAYes(words: String, needsYes: Bool) {
        #expect([DeviceStep.quick(.lockMac)].needsYes(after: words) == needsYes)
    }
}

@Suite struct FileWordsTests {
    private func file(_ name: String, _ time: TimeInterval = 0) -> FoundFile {
        FoundFile(url: URL(filePath: "/tmp/\(name)"), date: Date(timeIntervalSince1970: time))
    }

    @Test func everyWordHasToBeInTheNameAndTheNewestComesFirst() {
        let files = [file("Fee-Receipt_1.pdf", 1), file("fee receipt 2.pdf", 2), file("receipt.pdf", 3)]
        let fees = FileWords.best(files, for: "the latest fee receipts").map(\.name)
        #expect(fees == ["fee receipt 2.pdf", "Fee-Receipt_1.pdf"])
        #expect(FileWords.best(files, for: "receipt").map(\.name) == ["receipt.pdf"], "exactly the name")
        #expect(FileWords.best(files, for: "contract").isEmpty)
        #expect(FileWords.best((0..<9).map { file("scan \($0).png") }, for: "scan").count == FileWords.most)
    }

    @Test func nothingInTheWordsCanChangeTheSearch() {
        #expect(FileWords.split("\" || kMDItemFSName == \"*") == ["kmditemfsname"])
        #expect(FileWords.split("my latest file") == ["my", "latest", "file"])
    }
}
