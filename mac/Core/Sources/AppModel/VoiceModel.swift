import Core
import Foundation
import Observation
import os

/// Waits for its name, takes down what the person says next, and does it or shows the agent's plan for it.
///
/// Nothing that was heard is kept or written to the log. Words without the name in front go nowhere.
@MainActor @Observable
public final class VoiceModel {
    public enum Screen: Equatable, Sendable {
        case idle
        /// The name was heard. These are the words since then.
        case hearing(String)
        case planning(String)
        /// It happens right now, such as "Opening Spotify".
        case doing(String)
        /// Nothing happens before the person has answered.
        case review(VoiceReview)
        /// Something in it is not possible yet, so it is only shown.
        case plan([String])
        /// The next thing that is said is the answer, without the name.
        case question(String)
        case cannotDo(String)
        case failed(Notice)
    }

    /// How long to wait.
    public struct Pauses: Sendable {
        /// After a finished piece of speech, for more.
        var more = Duration.milliseconds(900)
        /// The same, when it is already clear what to do.
        var clear = Duration.milliseconds(60)
        /// The same, when it is about a file. Such a sentence more often goes on.
        var file = Duration.milliseconds(400)
        /// The same, in the middle of a piece. New words come about once a second, so by then there are none.
        var settled = Duration.milliseconds(1200)
        /// In the middle of a piece, in case its end never comes.
        var stuck = Duration.seconds(5)
        /// For the first word after the name.
        var first = Duration.seconds(5)
        /// To read what is being done.
        var doing = Duration.seconds(2)
        /// For the answer to a question.
        var answer = Duration.seconds(20)
        /// Before listening again, after the microphone went away.
        var retry = Duration.seconds(3)

        public init() {}
    }

    public internal(set) var screen = Screen.idle
    public private(set) var isOn = false
    public private(set) var problem: Notice?
    public var isAvailable: Bool { ears.isAvailable }
    public static var call: String { WakeName.call }

    private static let key = "listensForItsName"
    private let ears: any Ears
    let hands: any Hands
    private let agent: AgentService
    private let defaults: UserDefaults
    let pauses: Pauses
    let logger = Logger(subsystem: AppInfo.name, category: "voice")
    private var isLocked = false
    private var listening: Task<Void, Never>?
    private var waiting: Task<Void, Never>?
    var asking: Task<Void, Never>?
    private var job = ""

    /// Looked up once for each request, because that takes a moment.
    var apps: [String] = []
    /// Finished pieces since the name.
    private var said = ""
    /// The words of the piece that is being said now, and whether the name is in it.
    private var piece = ""
    private var hasName = false
    /// True until the piece that is being said now is final.
    var isInPiece = false
    /// Set when the person closes the panel in the middle of a piece, so that its end does not open it again.
    var skipsPiece = false
    /// A request that went to the model before the pause was over, and what to do with the answer. Nothing happens
    /// before the pause is over, because the person may go on talking.
    private var early: (request: String, answer: (@MainActor (VoiceModel) -> Void)?)?
    /// What was asked before, when these words are the answer to a question.
    var before = ""

    public init(
        ears: any Ears, hands: any Hands, agent: AgentService, defaults: UserDefaults = .standard,
        pauses: Pauses = Pauses()
    ) {
        self.ears = ears
        self.hands = hands
        self.agent = agent
        self.defaults = defaults
        self.pauses = pauses
        if ears.isAvailable, defaults.bool(forKey: Self.key) { start() }
    }

    /// The person has turned the switch. macOS may ask about the microphone now.
    public func turn(on isWanted: Bool) async {
        problem = nil
        guard isWanted else {
            isOn = false
            defaults.set(false, forKey: Self.key)
            stop()
            return
        }
        guard ears.isAvailable else { return }
        guard await ears.askForMicrophone() else {
            problem = .mayNotListen
            return
        }
        defaults.set(true, forKey: Self.key)
        start()
    }

    /// While the Mac is locked, the microphone is off.
    public func lockChanged(isLocked: Bool) {
        guard isLocked != self.isLocked else { return }
        self.isLocked = isLocked
        if isLocked { stop() } else if isOn { listen() }
    }

    /// Another microphone is in use, so listen to that one.
    public func microphoneChanged() {
        guard listening != nil else { return }
        listening?.cancel()
        listening = nil
        (isInPiece, skipsPiece) = (false, false)
        listen()
    }

    /// Puts away whatever is on screen, and goes on waiting for the name.
    public func dismiss() {
        skipsPiece = isInPiece
        reset()
    }

    func reset() {
        waiting?.cancel()
        asking?.cancel()
        (said, piece, hasName, before) = ("", "", false, "")
        early = nil
        screen = .idle
        guard !job.isEmpty else { return }
        let job = job
        self.job = ""
        Task { await agent.cancel(job: job) }
    }

    private func start() {
        isOn = true
        listen()
        // If it is missing, the person hears of it with the first request.
        Task { [agent] in try? await agent.startEarly() }
    }

    private func stop() {
        listening?.cancel()
        listening = nil
        reset()
        (isInPiece, skipsPiece) = (false, false)
    }

    private func listen() {
        guard !isLocked, listening == nil else { return }
        listening = Task { [weak self, ears, pauses, logger] in
            while !Task.isCancelled {
                do {
                    for try await heard in ears.listen() {
                        guard !Task.isCancelled, let self else { return }
                        problem = nil
                        hear(heard)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    logger.error("Cannot listen: \(type(of: error), privacy: .public)")
                    self?.problem = .cannotListen
                }
                // Another microphone, or the Mac was asleep.
                try? await Task.sleep(for: pauses.retry)
            }
        }
    }

    private func hear(_ heard: Heard) {
        defer { isInPiece = !heard.isFinal }
        guard !skipsPiece else {
            skipsPiece = !heard.isFinal
            return
        }
        if let words = WakeName.words(in: heard.text, isFinal: heard.isFinal) {
            // Whoever says the name again starts again.
            if !hasName {
                reset()
                apps = hands.apps
                logger.info("Heard the name")
                // Loading it takes longer than speaking.
                Task { [agent] in try? await agent.warm() }
            }
            hasName = true
            piece = words
        } else if hasName, WakeName.isAnother(heard.text) {
            // "Hey, bring back", and then "the old one". Nobody has called.
            return reset()
        } else if case .question(let question) = screen {
            before = "\(before) \(question)"
            piece = heard.text
        } else if case .hearing = screen {
            // The name can disappear when macOS changes its mind about a word. The words so far stay.
            if !hasName { piece = said.isEmpty ? QuickWords.more(heard.text) ?? heard.text : heard.text }
        } else if case .doing = screen, let more = QuickWords.more(heard.text) {
            // "Open Spotify", and after a breath: "and lock the Mac".
            piece = more
        } else {
            // "Never mind" also counts while something is on screen.
            if heard.isFinal, screen != .idle, WakeName.isGoodbye(heard.text) { reset() }
            return
        }
        let words = join(said, piece)
        screen = .hearing(words)
        if heard.isFinal { (said, piece, hasName) = (words, "", false) }
        getReady(for: words, isFinal: heard.isFinal)
        wait(pause(after: words, isFinal: heard.isFinal)) { $0.finish(words) }
    }

    private func pause(after words: String, isFinal: Bool) -> Duration {
        if words.isEmpty { return pauses.first }
        if isFinal, WakeName.isGoodbye(words) { return pauses.clear }
        guard let steps = quickSteps(for: words) else { return isFinal ? pauses.more : pauses.stuck }
        let hasFile = steps.contains { if case .find = $0 { true } else { false } }
        if hasFile { return isFinal ? pauses.file : pauses.stuck }
        return isFinal ? pauses.clear : pauses.settled
    }

    /// Saves time while the person still talks or pauses. It only thinks ahead, and does nothing.
    private func getReady(for words: String, isFinal: Bool) {
        let request = join(before, words)
        if let early, early.request != request {
            self.early = nil
            asking?.cancel()
            let job = job
            Task { [agent] in await agent.cancel(job: job) }
        }
        guard isFinal, !words.isEmpty, !WakeName.isGoodbye(words), quickSteps(for: words) == nil else { return }
        early = (request, nil)
        ask(request)
    }

    /// Does something after a while, unless something else is heard first.
    func wait(_ time: Duration, then act: @escaping @MainActor (VoiceModel) -> Void) {
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: time)
            if !Task.isCancelled, let self { act(self) }
        }
    }

    private func finish(_ words: String) {
        guard !words.isEmpty, !WakeName.isGoodbye(words) else { return dismiss() }
        let steps = quickSteps(for: words)
        let request = join(before, words)
        skipsPiece = isInPiece
        (said, piece, hasName, before) = ("", "", false, request)
        if let steps {
            prepare(steps) {
                $0.screen = .planning(words)
                $0.ask(request)
            }
            return
        }
        screen = .planning(words)
        let begun = early
        early = nil
        if begun?.request == request { begun?.answer?(self) } else { ask(request) }
    }

    /// Lets the model make a plan.
    private func ask(_ request: String) {
        job = "job_" + UUID().uuidString.lowercased()
        asking = Task { [agent, job, logger] in
            let start = ContinuousClock.now
            do {
                for await event in try await agent.ask(job: job, words: request) {
                    guard !Task.isCancelled, job == self.job else { return }
                    let time = "\(start.duration(to: .now))"
                    logger.info("\(job, privacy: .public) answered after \(time, privacy: .public)")
                    answer { $0.show(event) }
                    // Ollama forgets the model after five minutes, and he may ask for more.
                    try? await agent.warm()
                }
            } catch AgentError.missing {
                answer { $0.screen = .failed(.agentMissing) }
            } catch {
                logger.error("Could not ask the agent: \(error)")
                answer { $0.screen = .failed(.noPlan) }
            }
        }
    }

    /// Now, or once the pause is over.
    private func answer(_ act: @escaping @MainActor (VoiceModel) -> Void) {
        if early != nil { early?.answer = act } else { act(self) }
    }

    private func show(_ event: AgentEvent) {
        switch event {
        case .planned(let plan, let sentences, _):
            if let steps = plan.deviceSteps { prepare(steps) } else { screen = .plan(sentences) }
        case .question(let question):
            screen = .question(question)
            wait(pauses.answer) { $0.dismiss() }
        case .cannotDo(let reason): screen = .cannotDo(reason)
        case .nothing: reset()
        case .failed(let message): screen = .failed(Notice(title: "That didn't work", nextStep: message))
        case .crashed: screen = .failed(.noPlan)
        // The app does the steps of a spoken request itself, and not the agent.
        case .step, .done: break
        }
    }
}

private func join(_ first: String, _ second: String) -> String {
    [first, second].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
}
