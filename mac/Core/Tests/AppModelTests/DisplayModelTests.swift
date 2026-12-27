import Foundation
import Testing
@testable import AppModel
@testable import Core

private actor FakeSource: ScreenSource {
    private(set) var closed = 0
    func next() async -> ScreenPart? { ScreenPart(kind: .alive) }
    func close() async { closed += 1 }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct DisplayModelTests {
    private struct Broken: Error {}

    private let live = LivePhone()
    private let said = Locked<[String]>([])
    private let source = FakeSource()
    private let request = DisplayRequest(width: 2340, height: 1080, isLow: false)

    private func connect() {
        let line = live.opened {} say: { [said] text in said.with { $0.append(text) } }
        _ = live.received(.ready(port: 1), on: line, from: "10.0.0.2")
    }

    private func model(mayRecord: Bool = true, works: Bool = true) -> DisplayModel {
        DisplayModel(live: live, hooks: DisplayModel.Hooks(
            mayRecord: { mayRecord }, make: { [source] _ in if works { source } else { throw Broken() } }
        ))
    }

    @Test func nobodyGetsADisplayWithoutAsking() async {
        connect()
        let model = model()
        #expect(await model.open(request) == nil && model.state == .off)
    }

    @Test func withoutThePermissionItSaysWhatToDo() {
        connect()
        let model = model(mayRecord: false)
        model.ask()
        #expect(model.state == .off && model.problem == .mayNotRecord && said.with { $0.isEmpty })
    }

    @Test func itGoesAwayWhenThePhoneLeaves() async throws {
        connect()
        let model = model()
        model.ask()
        #expect(model.state == .asking && said.with { $0.last?.contains("\"wanted\":true") == true })
        let shown = try #require(await model.open(request))
        #expect(await shown.next() == ScreenPart(kind: .alive))
        #expect(model.state == .showing)
        await shown.close()
        await shown.close()
        #expect(model.state == .off)
        #expect(await source.closed == 1)
        #expect(await shown.next() == nil)
    }

    @Test func thePersonCanEndItHere() async throws {
        connect()
        let model = model()
        model.ask()
        let shown = try #require(await model.open(request))
        model.close()
        while await source.closed == 0 { await Task.yield() }
        #expect(await shown.next() == nil)
        #expect(model.state == .off && said.with { $0.last?.contains("\"wanted\":false") == true })
    }

    @Test func aMacThatCannotAddDisplaysSaysSo() async {
        connect()
        let model = model(works: false)
        model.ask()
        #expect(await model.open(request) == nil)
        #expect(model.state == .off && model.problem == .noDisplay)
    }

    @Test func theSharedExamplesAreUnderstood() throws {
        let folder = URL(filePath: #filePath).appending(path: "../../../../../protocol/examples").standardized
        let valid = try Data(contentsOf: folder.appending(path: "valid/display.open.json"))
        #expect(DisplayRequest(json: valid) == request)
        #expect(DisplayRequest(json: try Data(contentsOf: folder.appending(path: "invalid/display.open.json"))) == nil)
    }
}
