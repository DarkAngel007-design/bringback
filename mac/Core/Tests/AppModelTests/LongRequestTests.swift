@testable import AppModel
@testable import Core
import Foundation
import Testing

/// One request that is read again from its beginning, as the app does it.
extension VoiceModelTests {
    @Test func theFirstPartHappensWhileThePersonStillTalks() async throws {
        let model = try await model()
        ears.goOn("Hey, bring back, open Spotify.", part: 1)
        try await until { self.hands.did == ["open Spotify"] }
        ears.goOn("Hey, bring back, open Spotify and play the", part: 1, isPause: false)
        try await until { model.screen == .hearing("open Spotify and play the") }
        ears.goOn("Hey, bring back, open Spotify, and play the music I last heard.", part: 1)
        try await until { self.hands.did.count == 2 }
        #expect(hands.did == ["open Spotify", "Play on Spotify"] && asked().isEmpty)
        // The same once more changes nothing.
        ears.goOn("Hey, bring back. Open Spotify and play the music I last heard", part: 1)
        try await until { model.screen == .idle }
        #expect(hands.did.count == 2)
    }

    @Test func whatIsBeingDoneGoesOnWhileMoreIsSaid() async throws {
        let model = try await model()
        hands.takes = .milliseconds(150)
        ears.goOn("Hey, bring back, play music.", part: 1)
        try await until { model.screen == .doing("Play music") }
        ears.goOn("Hey, bring back, play music and turn it up.", part: 1)
        try await until { self.hands.did.count == 2 }
        #expect(hands.did == ["Play music", "Louder"])
    }

    @Test func aCompoundRequestWaitsForTheWholePlan() async throws {
        let model = try await model()
        ears.goOn("Hey, bring back, open Spotify and add dentist to my calendar.", part: 1)
        try await until { model.screen == .plan(["The plan"]) }
        #expect(hands.did.isEmpty)
        #expect(asked() == ["open Spotify and add dentist to my calendar."])
    }

    @Test func neverMindAndThenSomethingElse() async throws {
        let model = try await model()
        ears.goOn("Hey, bring back, never mind.", part: 1)
        try await until { model.screen == .idle }
        try await Task.sleep(for: .milliseconds(60))
        ears.goOn("Hey, bring back, never mind. Open Mail.", part: 1)
        try await until { self.hands.did == ["open Mail"] }
    }

    @Test func aPanelThatWasClosedStaysClosed() async throws {
        let model = try await model()
        ears.goOn("Hey, bring back, open", part: 1, isPause: false)
        try await until { model.screen == .hearing("open") }
        model.dismiss()
        ears.goOn("Hey, bring back, open Mail.", part: 1)
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.screen == .idle && hands.did.isEmpty)
        ears.goOn("Hey, bring back, open Mail.", part: 2)
        try await until { self.hands.did == ["open Mail"] }
    }

    @Test func moreWordsReplaceTheQuestionToTheModel() async throws {
        let model = try await model(ask: "case \"$line\" in *Tuesday*) \(Self.plans) ;; esac")
        ears.goOn("Hey, bring back, add dentist to my calendar.", part: 1)
        try await until { if case .planning = model.screen { true } else { false } }
        ears.goOn("Hey, bring back, add dentist to my calendar on Tuesday.", part: 1)
        try await until { model.screen == .plan(["The plan"]) }
        #expect(asked().last == "add dentist to my calendar on Tuesday.")
    }

    @Test func whatFailsSaysWhy() async throws {
        let model = try await model()
        hands.isWorking = false
        ears.goOn("Hey, bring back, pause the music.", part: 1)
        try await until { model.screen == .failed(.didNotWork(.media(.pause, nil))) }
    }

    /// On 2026-12-29 it took down everything that the owner said to somebody else afterwards.
    @Test func whatIsSaidAfterwardsToSomebodyElseIsNotForIt() async throws {
        let model = try await model(doing: .seconds(1))
        ears.goOn("Hey, bring back, open Spotify.", part: 1)
        try await until { model.screen == .doing("Opening Spotify") }
        ears.goOn("Hey, bring back, open Spotify. So the thing", part: 1, isPause: false)
        ears.goOn("Hey, bring back, open Spotify. So the thing is that it listens to me.", part: 1)
        ears.goOn("Hey, bring back, open Spotify. So the thing is that it listens to me. And lock the Mac.", part: 1)
        ears.goOn("And open Mail, I did not say that.", part: 2)
        try await until { model.screen == .idle }
        #expect(hands.did == ["open Spotify"] && asked().isEmpty && ears.requestsOver >= 1)
    }

    @Test func theTimeDoesNotRunOutInTheMiddleOfNeverMind() async throws {
        let time = HeldTime(.seconds(600))
        let model = try await model(doing: time.held, time: time)
        ears.goOn("Hey, bring back, open Spotify.", part: 1)
        try await until { model.screen == .doing("Opening Spotify") && time.waits == 1 }
        ears.goOn("Hey, bring back, open Spotify. Never", part: 1, isPause: false)
        // The time begins again, and the end of the first one closes nothing.
        try await until { time.waits == 2 }
        await time.end(0)
        #expect(model.screen == .doing("Opening Spotify"))
        ears.goOn("Hey, bring back, open Spotify. Never mind.", part: 1)
        ears.goOn("Hey, bring back, open Spotify. Never mind. Open Mail.", part: 1)
        try await until { self.hands.did == ["open Spotify", "open Mail"] && time.waits == 3 }
        await time.end(1)
        #expect(model.screen == .doing("Opening Mail"))
        await time.end(2)
        try await until { model.screen == .idle }
    }

    @Test func nothingBringsAClosedMessageBackButTheName() async throws {
        let model = try await model()
        hands.isWorking = false
        ears.goOn("Hey, bring back, play music.", part: 1)
        try await until { model.screen == .failed(.didNotWork(.media(.play, nil))) }
        ears.goOn("Hey, bring back, play music. Why does it say that?", part: 1)
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.screen == .failed(.didNotWork(.media(.play, nil))))
        model.dismiss()
        ears.goOn("Hey, bring back, play music. Why does it say that? And open Mail.", part: 1)
        ears.goOn("There are two buttons, and OK does nothing.", part: 2)
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.screen == .idle && asked().isEmpty)
        hands.isWorking = true
        ears.goOn("Hey, bring back, open Mail.", part: 3)
        try await until { self.hands.did == ["open Mail"] }
    }

    /// The owner wanted to correct a plan with the keyboard, on 2026-12-29.
    @Test func aRequestCanBeCorrectedByTyping() async throws {
        let model = try await model()
        ears.goOn("Hey, bring back, add dentist to my calendar.", part: 1)
        try await until { model.screen == .plan(["The plan"]) }
        model.edit()
        #expect(model.screen == .editing("add dentist to my calendar."))
        // Talking to somebody meanwhile changes nothing, and nobody can say yes to the old plan.
        ears.goOn("No, never mind, I'm just typing.", part: 2)
        model.approve()
        model.submit("  ")
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.screen == .editing("add dentist to my calendar."))
        model.submit("add dentist to my calendar on Friday")
        try await until { model.screen == .plan(["The plan"]) }
        #expect(asked().last == "add dentist to my calendar on Friday" && hands.did.isEmpty)
    }

    @Test func whatFailedCanBeTriedInOtherWords() async throws {
        let model = try await model()
        hands.isWorking = false
        ears.goOn("Hey, bring back, open Mail.", part: 1)
        try await until { model.screen == .failed(.didNotOpen("Mail")) }
        hands.isWorking = true
        model.edit()
        model.submit("open Mail")
        try await until { self.hands.did == ["open Mail"] }
        try await until { model.screen == .idle }
        model.edit()
        #expect(model.screen == .idle, "there is nothing to correct any more")
    }

    @Test func typingWhileItThinksStopsTheOldQuestion() async throws {
        let model = try await model(ask: "case \"$line\" in *Friday*) \(Self.plans) ;; esac")
        ears.goOn("Hey, bring back, add dentist to my calendar.", part: 1)
        try await until { if case .planning = model.screen { true } else { false } }
        model.edit()
        model.submit("add dentist on Friday")
        try await until { model.screen == .plan(["The plan"]) }
    }
}
