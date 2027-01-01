@testable import AppModel
@testable import Core
import Foundation
import Testing

@Suite struct BrainChoiceTests {
    private let suite = "brain \(UUID())"

    @Test func nothingIsChosenBeforeThePersonDoes() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(BrainChoice.saved(in: defaults) == nil)
        // A suggestion is not a choice.
        #expect(BrainChoice.savedModel(of: .local, in: defaults) == "qwen3.5:9b")
        BrainChoice(service: .anthropic, model: "claude-opus-5-6").save(in: defaults)
        #expect(BrainChoice.saved(in: defaults) == BrainChoice(service: .anthropic, model: "claude-opus-5-6"))
        // What an earlier version saved still counts.
        defaults.set("local", forKey: "brain.provider")
        #expect(BrainChoice.saved(in: defaults) == .standard)
        defaults.set("somebody", forKey: "brain.provider")
        #expect(BrainChoice.saved(in: defaults) == nil)
    }

    @Test func thePlanNamesWhoReceivesWhat() {
        let cloud = BrainChoice(service: .anthropic, model: "claude-opus-5-6")
        #expect(cloud.note(seen: "your words") == "Planned by claude-opus-5-6. Anthropic receives your words.")
        #expect(BrainChoice.standard.note(seen: "your words") == "Planned on this Mac.")
        #expect(BrainChoice.Service.google.keyVariable == "GOOGLE_API_KEY")
        #expect(BrainChoice.Service.local.keyVariable == nil)
    }
}

extension VoiceModelTests {
    @Test func aRequestWaitsForTheChoiceAndThenGoesOn() async throws {
        var chosen: BrainChoice?
        var questions = 0
        let model = try await model { chosen }
        model.onUnchosen = { questions += 1 }
        ears.say("Hey, bring back, tidy Spotify.")
        try await until { model.screen == .failed(.noModel) }
        #expect(questions == 1 && asked().isEmpty)
        // Still nothing was chosen.
        model.stopPlanning()
        model.goOn()
        #expect(model.screen == .failed(.noModel) && questions == 2 && asked().isEmpty)
        chosen = .standard
        model.stopPlanning()
        model.goOn()
        try await until { model.screen == .plan(["The plan"]) }
        #expect(asked() == ["tidy Spotify."])
        // A plan of the old model does not outlive another choice.
        model.stopPlanning()
        #expect(model.screen == .idle)
    }

    @Test func simpleRequestsNeedNoModel() async throws {
        let model = try await model { nil }
        ears.say("Hey, bring back, open Spotify.")
        try await until { self.hands.did == ["open Spotify"] }
        #expect(asked().isEmpty)
    }

    @Test func aPlanFromTheCloudSaysSo() async throws {
        let claude = BrainChoice(service: .anthropic, model: "claude-opus-5-6")
        let steps = #"{"tool":"open_app","args":{"name":"Word"}},"#
            + #"{"tool":"surface_action","args":{"target":"Word","operation":"focus","label":"Search"}}"#
        let model = try await model(ask: Self.planned(steps)) { claude }
        ears.say("Hey Bringback, prepare a search in Word.")
        try await until { if case .review = model.screen { true } else { false } }
        #expect(model.review?.planner == claude)
        model.stopAfter(0)
        #expect(model.review?.planner == claude)
    }
}

extension VoiceModel {
    fileprivate var review: VoiceReview? { if case .review(let review) = screen { review } else { nil } }
}
