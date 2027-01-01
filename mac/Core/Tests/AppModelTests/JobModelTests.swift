@testable import AppModel
@testable import Core
import Foundation
import Testing

private let examples = URL(filePath: #filePath)
    .deletingLastPathComponent().appending(path: "../../../../protocol/examples/agent.json").standardized

@MainActor @Suite(.timeLimit(.minutes(1))) final class JobModelTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Jobs \(UUID())")
    private var results: URL { folder.appending(path: "results") }
    private var photo: URL { folder.appending(path: "a.jpg") }

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("photo".utf8).write(to: photo)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func model(plan: String = FakeAgent.plans, run: String = FakeAgent.works) throws -> JobModel {
        let program = try FakeAgent.program(in: folder, plan: plan, run: run)
        return JobModel(agent: AgentService(program: program), results: results)
    }

    private func wait(_ model: JobModel, until isRight: (JobModel.Screen) -> Bool) async throws {
        while !isRight(model.screen) { try await Task.sleep(for: .milliseconds(5)) }
    }

    private func plan(_ model: JobModel) async throws {
        model.drop([photo])
        model.submit("make notes")
        try await wait(model) { if case .review = $0 { true } else { false } }
    }

    /// Everything the app wrote to the agent, one request per line.
    private func asked() throws -> [String] {
        let text = try String(contentsOf: folder.appending(path: "asked.txt"), encoding: .utf8)
        return text.split(separator: "\n").map(String.init)
    }

    @Test func sharedExamplesAreUnderstood() throws {
        let all = try JSONSerialization.jsonObject(with: Data(contentsOf: examples)) as? [String: [[String: Any]]]
        let answers = try #require(all?["from_agent"])
        #expect(answers.count == 7)
        for answer in answers {
            let read = AgentEvent.read(try JSONSerialization.data(withJSONObject: answer))
            #expect(read?.job == "job_01", "\(answer)")
        }
        let asked = try #require(all?["from_app"])
        let plan = AgentPlan(json: try JSONSerialization.data(withJSONObject: try #require(asked[1]["plan"])))
        let files = [URL(filePath: "/Users/me/board.jpg")]
        let mine: [AgentRequest] = [
            .plan(job: "job_01", instruction: "make notes", files: files),
            .run(job: "job_01", plan: plan, files: files, folder: URL(filePath: "/tmp/job_01")), .cancel(job: "job_01"),
            .ask(job: "job_01", words: "open Spotify"), .warm(job: "job_01")
        ]
        #expect(mine.count == asked.count)
        for (request, example) in zip(mine, asked) {
            let line = try JSONSerialization.jsonObject(with: request.line()) as? NSDictionary
            #expect(line == example as NSDictionary)
        }
    }

    @Test func jobGoesFromFilesToAResult() async throws {
        let model = try model()
        model.drop([photo])
        #expect(model.screen == .ask([photo]))
        model.submit(" make notes ")
        #expect(model.screen == .planning("make notes"))
        try await wait(model) { $0 == .review(sentences: ["Read it", "Make it"], unused: ["b.jpg"]) }
        #expect(!FileManager.default.fileExists(atPath: results.path))
        model.approve()
        try await wait(model) { if case .done = $0 { true } else { false } }
        #expect(model.screen == .done([results.appending(path: "notes.pdf")], remarks: ["b.jpg: No text was found."]))
        #expect(try Data(contentsOf: photo) == Data("photo".utf8))
    }

    @Test func aJobWaitsForTheChoiceOfAModel() async throws {
        let claude = BrainChoice(service: .anthropic, model: "claude-opus-5-6")
        var chosen: BrainChoice?
        var questions = 0
        let program = try FakeAgent.program(in: folder, plan: FakeAgent.plans, run: FakeAgent.works)
        let model = JobModel(agent: AgentService(program: program), results: results) { chosen }
        model.onUnchosen = { questions += 1 }
        var news: [JobNews] = []
        model.onNews = { if let new = $0 { news.append(new) } }
        model.drop([photo])
        model.submit("make notes")
        #expect(model.screen == .ask([photo]) && model.wish == "make notes" && questions == 1 && news.isEmpty)
        chosen = claude
        model.stopPlanning()
        model.goOn()
        try await wait(model) { if case .review = $0 { true } else { false } }
        #expect(model.planner == claude)
        #expect(!news.isEmpty && news.allSatisfy { $0.isCloud && $0.model == "claude-opus-5-6" })
        // A plan of the old model does not outlive another choice.
        model.stopPlanning()
        #expect(model.screen == .idle)
        model.goOn()
        #expect(model.screen == .idle)
    }

    @Test func nothingRunsWithoutApproval() async throws {
        let model = try model()
        try await plan(model)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try asked().count == 1)
        model.cancel()
        model.approve()
        try await Task.sleep(for: .milliseconds(100))
        #expect(try !asked().contains { $0.contains("\"type\":\"run\"") })
        #expect(model.screen == .idle)
    }

    @Test func aPlanCanBeChangedByTyping() async throws {
        let model = try model()
        var heard: [JobNews?] = []
        model.onNews = { heard.append($0) }
        try await plan(model)
        let old = try #require((heard.last ?? nil)?.plan)
        model.change()
        #expect(model.screen == .ask([photo]) && model.wish == "make notes")
        #expect(!model.decide(old, isApproved: true), "the old plan is gone, also for the phone")
        model.submit("copy the page as it is")
        try await wait(model) { if case .review = $0 { true } else { false } }
        #expect((heard.last ?? nil)?.plan != old)
        model.cancel()
        model.change()
        #expect(model.screen == .idle)
        model.drop([photo])
        #expect(model.wish.isEmpty)
    }

    /// The phone answers a plan by its name, so an answer to an older one does nothing.
    @Test func thePhoneAnswersExactlyThePlanThatWaits() async throws {
        let model = try model()
        var heard: [JobNews?] = []
        model.onNews = { heard.append($0) }
        try await plan(model)
        let news = try #require(heard.last ?? nil)
        #expect(news.state == .awaitingApproval && !news.steps.isEmpty)
        let plan = try #require(news.plan)
        #expect(!model.decide("plan_other", isApproved: true))
        #expect(try !asked().contains { $0.contains("\"type\":\"run\"") })
        #expect(model.decide(plan, isApproved: true))
        #expect(!model.decide(plan, isApproved: false))
        try await wait(model) { if case .done = $0 { true } else { false } }
        #expect(heard.compactMap { $0?.state }.contains(.running) && heard.last??.state == .done)
    }

    @Test func approvedPlanIsSentBackUnchanged() async throws {
        let model = try model()
        try await plan(model)
        model.approve()
        model.approve()
        try await wait(model) { if case .done = $0 { true } else { false } }
        let runs = try asked().filter { $0.contains("\"type\":\"run\"") }
        #expect(runs.count == 1)
        let sent = try JSONSerialization.jsonObject(with: Data(runs[0].utf8)) as? [String: Any]
        #expect(sent?["plan"] as? NSDictionary == ["steps": [["id": "s1", "max_mb": 1.5]]])
    }

    @Test func resultNeverReplacesAFile() async throws {
        try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: results.appending(path: "notes.pdf"))
        let model = try model()
        try await plan(model)
        model.approve()
        try await wait(model) { if case .done = $0 { true } else { false } }
        #expect(try Data(contentsOf: results.appending(path: "notes.pdf")) == Data("mine".utf8))
        #expect(FileManager.default.fileExists(atPath: results.appending(path: "notes 2.pdf").path))
    }

    @Test func fileFromOutsideTheJobIsNotTaken() async throws {
        // The agent claims that the original photo is its result.
        let claim = #"say "\"type\":\"done\",\"files\":[\"$PWD/a.jpg\"],\"remarks\":[]""#
        let model = try model(run: claim)
        try await plan(model)
        model.approve()
        try await wait(model) { if case .failed = $0 { true } else { false } }
        #expect(FileManager.default.fileExists(atPath: photo.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: results.path).isEmpty)
    }

    @Test func crashIsReportedAndTheNextJobWorks() async throws {
        // Ends in the middle of the first plan, and works from the second start on.
        let model = try model(plan: "if [ -e crashed ]; then \(FakeAgent.plans); else touch crashed; exit 3; fi")
        model.drop([photo])
        model.submit("make notes")
        try await wait(model) { if case .failed = $0 { true } else { false } }
        try await plan(model)
    }

    @Test(arguments: [
        ("say '\"type\":\"cannot_do\",\"reason\":\"No email.\"'", JobModel.Screen.cannotDo("No email.")),
        ("say '\"type\":\"failed\",\"message\":\"Ollama is closed.\"'",
         .failed(.init(title: "That didn't work", nextStep: "Ollama is closed.")))
    ])
    func whatTheAgentSaysIsShown(plan: String, screen: JobModel.Screen) async throws {
        let model = try model(plan: plan)
        model.drop([photo])
        model.submit("email it")
        try await wait(model) { $0 == screen }
    }

    @Test func missingAgentIsAClearProblem() async throws {
        let model = JobModel(agent: AgentService(program: nil), results: results)
        model.drop([photo])
        model.submit("make notes")
        try await wait(model) { if case .failed(let notice) = $0 { notice.title.contains("installed") } else { false } }
    }

    @Test func newFilesDoNotPushAwayARunningJob() async throws {
        let model = try model(plan: ":")
        model.drop([photo])
        model.submit("make notes")
        #expect(model.isBusy)
        model.drop([results])
        #expect(model.screen == .planning("make notes"))
        model.submit("something else")
        #expect(model.screen == .planning("make notes"))
        model.cancel()
        #expect(!model.isBusy)
    }
}
