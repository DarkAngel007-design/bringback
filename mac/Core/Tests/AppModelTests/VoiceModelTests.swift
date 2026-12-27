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

/// Stands in for the microphone.
@MainActor private final class FakeEars: Ears {
    var isAvailable = true
    var isAllowed = true
    private(set) var isListening = false
    private(set) var starts = 0
    private var speech: AsyncThrowingStream<Heard, any Error>.Continuation?

    func askForMicrophone() async -> Bool { isAllowed }

    func listen() -> AsyncThrowingStream<Heard, any Error> {
        let (stream, continuation) = AsyncThrowingStream<Heard, any Error>.makeStream()
        speech = continuation
        starts += 1
        isListening = true
        continuation.onTermination = { _ in Task { @MainActor in self.isListening = false } }
        return stream
    }

    /// As macOS does it: the same piece again and again, with more words each time, and then once more.
    func say(_ text: String) {
        let words = text.split(separator: " ")
        for count in 1...words.count { begin(words.prefix(count).joined(separator: " ")) }
        speech?.yield(Heard(text, isFinal: true))
    }

    func begin(_ text: String) { speech?.yield(Heard(text, isFinal: false)) }
    func end(_ text: String) { speech?.yield(Heard(text, isFinal: true)) }
    func fail() { speech?.finish(throwing: CocoaError(.fileNoSuchFile)) }
}

@MainActor @Suite(.timeLimit(.minutes(1))) final class VoiceModelTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Voice \(UUID())")
    private let suite = "voice \(UUID())"
    private let ears = FakeEars()
    private var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }
    private static let plans = """
    say '"type":"planned","plan":{"steps":[]},"sentences":["Open Spotify on the Mac"],"unused":[]'
    """

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func model(ask: String = plans, first: Duration = .seconds(30)) async throws -> VoiceModel {
        var pauses = VoiceModel.Pauses()
        (pauses.more, pauses.retry, pauses.first) = (.milliseconds(60), .milliseconds(20), first)
        let agent = AgentService(program: try FakeAgent.program(in: folder, ask: ask))
        let model = VoiceModel(ears: ears, agent: agent, defaults: defaults, pauses: pauses)
        await model.turn(on: true)
        try await until { self.ears.isListening }
        return model
    }

    private func until(_ isRight: () -> Bool) async throws {
        while !isRight() { try await Task.sleep(for: .milliseconds(5)) }
    }

    /// The words of every request that reached the agent.
    private func asked() -> [String] {
        let text = (try? String(contentsOf: folder.appending(path: "asked.txt"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap {
            let request = try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
            return request?["words"] as? String
        }
    }

    @Test func theNameAndARequestInOneBreathGiveAPlan() async throws {
        let model = try await model()
        ears.say("Hey, bring back, open Spotify.")
        try await until { model.screen == .plan(["Open Spotify on the Mac"]) }
        #expect(asked() == ["open Spotify."])
        model.dismiss()
        #expect(model.screen == .idle)
    }

    @Test func thePersonMayPauseAfterTheNameAndInTheMiddle() async throws {
        let model = try await model()
        ears.say("Hey, bring back.")
        try await until { model.screen == .hearing("") }
        try await Task.sleep(for: .milliseconds(100))
        ears.say("Put the receipt on my phone")
        ears.say("and open Spotify.")
        try await until { if case .plan = model.screen { true } else { false } }
        #expect(asked() == ["Put the receipt on my phone and open Spotify."])
    }

    @Test func wordsWithoutTheNameGoNowhere() async throws {
        let model = try await model()
        ears.say("We should bring back the old design. Open Spotify.")
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.screen == .idle && asked().isEmpty)
    }

    @Test func wordsSurviveWhenMacOSChangesItsMindAboutTheName() async throws {
        let model = try await model()
        ears.begin("Hey bring back open Spotify")
        ears.end("Hey, bringing back open Spotify.")
        try await until { !self.asked().isEmpty }
        #expect(asked() == ["open Spotify"])
        model.dismiss()
    }

    @Test func aQuestionIsAnsweredWithoutTheName() async throws {
        let answer = """
        case "$line" in *Tuesday*) \(Self.plans) ;; *) say '"type":"question","question":"Which day?"' ;; esac
        """
        let model = try await model(ask: answer)
        ears.say("Hey, bring back, add dentist to my calendar.")
        try await until { model.screen == .question("Which day?") }
        ears.say("On Tuesday.")
        try await until { if case .plan = model.screen { true } else { false } }
        #expect(asked().last == "add dentist to my calendar. Which day? On Tuesday.")
    }

    @Test(arguments: ["Hey, bring back, never mind.", "Hey, bring back."])
    func thePanelClosesByItself(words: String) async throws {
        let model = try await model(first: .milliseconds(80))
        ears.say(words)
        try await until { model.screen != .idle }
        try await until { model.screen == .idle }
        #expect(asked().isEmpty)
    }

    @Test func theEndOfASentenceDoesNotOpenAClosedPanelAgain() async throws {
        let model = try await model()
        ears.begin("Hey, bring back, open")
        try await until { model.screen == .hearing("open") }
        model.dismiss()
        ears.end("Hey, bring back, open Spotify.")
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.screen == .idle && asked().isEmpty)
        ears.say("Hey, bring back, open Spotify.")
        try await until { model.screen != .idle }
    }

    @Test func theNameStartsAgainWhileAPlanIsBeingMade() async throws {
        let model = try await model(ask: "case \"$line\" in *Notes*) \(Self.plans) ;; esac")
        ears.say("Hey, bring back, open Mail.")
        try await until { model.screen == .planning("open Mail.") }
        ears.say("Hey, bring back, open Notes.")
        try await until { if case .plan = model.screen { true } else { false } }
        #expect(asked().last == "open Notes.")
    }

    @Test func theMicrophoneIsOffWhileTheMacIsLocked() async throws {
        let model = try await model()
        ears.begin("Hey, bring back, open")
        try await until { model.screen != .idle }
        model.lockChanged(isLocked: true)
        try await until { !self.ears.isListening }
        #expect(model.screen == .idle && model.isOn)
        model.lockChanged(isLocked: false)
        try await until { self.ears.isListening }
        await model.turn(on: false)
        try await until { !self.ears.isListening }
        model.lockChanged(isLocked: true)
        model.lockChanged(isLocked: false)
        try await Task.sleep(for: .milliseconds(60))
        #expect(ears.starts == 2)
    }

    @Test func itListensAgainWhenTheMicrophoneComesBack() async throws {
        let model = try await model()
        ears.fail()
        try await until { self.ears.starts == 2 }
        #expect(model.problem == .cannotListen)
        ears.say("Hey, bring back.")
        try await until { model.problem == nil }
    }

    @Test func theSwitchStartsOffIsRememberedAndNeedsTheMicrophone() async throws {
        let agent = AgentService(program: nil)
        let model = VoiceModel(ears: ears, agent: agent, defaults: defaults)
        #expect(!model.isOn && ears.starts == 0)
        ears.isAllowed = false
        await model.turn(on: true)
        #expect(!model.isOn && model.problem == .mayNotListen)
        ears.isAllowed = true
        await model.turn(on: true)
        #expect(model.isOn && model.problem == nil)
        #expect(VoiceModel(ears: ears, agent: agent, defaults: defaults).isOn)
    }

    @Test func aMissingAgentIsAClearProblem() async throws {
        var pauses = VoiceModel.Pauses()
        pauses.more = .milliseconds(20)
        let model = VoiceModel(ears: ears, agent: AgentService(program: nil), defaults: defaults, pauses: pauses)
        await model.turn(on: true)
        try await until { self.ears.isListening }
        ears.say("Hey, bring back, open Spotify.")
        try await until { model.screen == .failed(.agentMissing) }
    }
}
