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
        /// The person corrects these words with the keyboard.
        case editing(String)

        /// The person reads this, and speaks to it only if it asks.
        var isAnswer: Bool {
            switch self {
            case .review, .plan, .question, .cannotDo, .failed, .editing: true
            case .idle, .hearing, .planning, .doing: false
            }
        }
    }

    /// How long to wait.
    public struct Pauses: Sendable {
        /// After a pause, for more.
        var more = Duration.milliseconds(900)
        /// The same, when it is already clear what to do.
        var clear = Duration.milliseconds(20)
        /// The same, when more words could change it: a file, "Google" before "Chrome", or locking the Mac.
        var careful = Duration.milliseconds(600)
        /// The same, when the last word shows that more is coming, such as "and" or "the".
        var unfinished = Duration.milliseconds(2500)
        /// While somebody talks, in case the noise around never lets it end. New words come three times a second.
        var settled = Duration.milliseconds(800)
        var stuck = Duration.seconds(3)
        /// For the first word after the name.
        var first = Duration.seconds(5)
        /// To add something while the model already thinks.
        var adding = Duration.seconds(2)
        /// To read what is being done.
        var doing = Duration.milliseconds(2800)
        /// For the answer to a question.
        var answer = Duration.seconds(10)
        /// Before listening again, after the microphone went away.
        var retry = Duration.seconds(3)
        /// How it waits. The tests put their own clock here, so that a slow machine changes nothing.
        var sleep: @MainActor @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }

        public init() {}
    }

    public internal(set) var screen = Screen.idle {
        didSet { if screen != oldValue, screen.isAnswer { endRequest() } }
    }
    public private(set) var isOn = false
    public private(set) var problem: Notice?
    public var isAvailable: Bool { ears.isAvailable }
    public static var call: String { WakeName.call }

    private static let key = "listensForItsName"
    private let ears: any Ears
    let hands: any Hands
    let agent: AgentService
    let defaults: UserDefaults
    let pauses: Pauses
    let logger = Logger(subsystem: AppInfo.name, category: "voice")
    private var isLocked = false
    private var listening: Task<Void, Never>?
    private var waiting: Task<Void, Never>?
    var asking: Task<Void, Never>?
    private var job = ""
    private let choice: () -> BrainChoice?
    /// The person has to choose a model before this request can be planned.
    public var onUnchosen: (@MainActor () -> Void)?
    /// What the model would have been asked.
    var unplanned: String?

    /// Looked up once for each request, because that takes a moment.
    var apps: [String] = []
    var request = RequestWords()
    /// What is being done or was just done. The person may still be talking, and then only the rest is new.
    var handled: (words: String, steps: [DeviceStep])?
    var handledAt = ContinuousClock.now
    /// What the person can correct: the words that the plan on screen was made from.
    var wish = ""
    /// The speech whose request is over. Nothing else in it counts.
    var closed: Int?
    var isOver = false
    var part: Int?
    /// What is being done right now. Another request waits for its end.
    var acting: Task<Void, Never>?
    /// True until the piece that is being said now is final.
    var isInPiece = false
    /// Set when the person closes the panel in the middle of a piece, so that its end does not open it again.
    var skipsPiece = false
    /// A request that went to the model before the pause was over, and what to do with the answer. Nothing happens
    /// before the pause is over, because the person may go on talking.
    var early: (request: String, answer: (@MainActor (VoiceModel) -> Void)?)?
    /// What was asked before, when these words are the answer to a question.
    var clarification: String?
    var before = ""

    public init(
        ears: any Ears, hands: any Hands, agent: AgentService, defaults: UserDefaults = .standard,
        pauses: Pauses = Pauses(), choice: @escaping () -> BrainChoice? = { .standard }
    ) {
        self.choice = choice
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
        (isInPiece, skipsPiece, part) = (false, false, nil)
        listen()
    }

    /// Puts away whatever is on screen, and goes on waiting for the name.
    public func dismiss() {
        // The rest of this sentence is not for a panel that is closed.
        skipsPiece = isInPiece && part == nil
        acting?.cancel()
        endRequest()
        reset()
    }

    /// From now on, only the name begins something.
    func endRequest() {
        (closed, isOver) = (part, true)
        ears.requestIsOver()
    }

    func reset() {
        waiting?.cancel()
        request.clear()
        clarification = nil
        before = ""
        screen = .idle
        stopAsking()
    }

    func stopAsking() {
        asking?.cancel()
        early = nil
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

    /// Does something after a while, unless something else is heard first.
    func wait(_ time: Duration, then act: @escaping @MainActor (VoiceModel) -> Void) {
        waiting?.cancel()
        waiting = Task { [weak self, sleep = pauses.sleep] in
            await sleep(time)
            if !Task.isCancelled, let self { act(self) }
        }
    }

    func finish(_ words: String) {
        guard !words.isEmpty, !WakeName.isGoodbye(words) else { return putAway() }
        skipsPiece = isInPiece && part == nil
        let question = question(for: words)
        let steps = quickSteps(for: words)
        let known = handled?.steps ?? []
        handled = (words, known)
        handledAt = .now
        request.clear()
        if let steps {
            before = join(before, words)
            wish = before
            let new = steps.after(known)
            guard !new.isEmpty else {
                // "Open Spotify", and then "please".
                screen = .doing(VoiceReview(steps: known, choices: [], needsYes: false).sentences.last ?? "")
                return wait(pauses.doing) { $0.closeQuietly() }
            }
            prepare(new) {
                $0.screen = .planning(words)
                $0.ask(question)
            }
            return
        }
        before = question
        wish = clarification == nil ? question : join(wish, words)
        screen = .planning(words)
        let begun = early
        early = nil
        if begun?.request == question { begun?.answer?(self) } else { ask(question) }
    }

    /// Lets the model make a plan.
    func ask(_ request: String) {
        job = "job_" + UUID().uuidString.lowercased()
        asking?.cancel()
        guard let planner = choice() else {
            answer {
                $0.unplanned = request
                $0.screen = .failed(.noModel)
                $0.onUnchosen?()
            }
            return
        }
        asking = Task { [agent, job, logger] in
            let start = ContinuousClock.now
            do {
                for await event in try await agent.ask(job: job, words: request) {
                    guard !Task.isCancelled, job == self.job else { return }
                    let time = "\(start.duration(to: .now))"
                    logger.info("\(job, privacy: .public) answered after \(time, privacy: .public)")
                    answer { $0.show(event, from: planner) }
                    // Ollama forgets the model after five minutes, and he may ask for more.
                    try? await agent.warm()
                }
            } catch AgentError.missing {
                guard !Task.isCancelled, job == self.job else { return }
                answer { $0.screen = .failed(.agentMissing) }
            } catch {
                guard !Task.isCancelled, job == self.job else { return }
                logger.error("Could not ask the agent: \(error)")
                answer { $0.screen = .failed(.noPlan) }
            }
        }
    }

    /// Now, or once the pause is over.
    private func answer(_ act: @escaping @MainActor (VoiceModel) -> Void) {
        if early != nil { early?.answer = act } else { act(self) }
    }
}

extension VoiceModel {
    private func show(_ event: AgentEvent, from planner: BrainChoice) {
        switch event {
        case .planned(let plan, let sentences, _):
            guard let steps = plan.deviceSteps else {
                screen = .plan(sentences)
                return
            }
            // What was done while the person was still talking does not happen twice.
            let new = steps.after(handled?.steps ?? [])
            if new.isEmpty { return reset() }
            prepare(new, requiresReview: clarification != nil || plan.requiresReview, planner: planner)
        case .question(let question):
            clarification = question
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

    /// The words so far are over. More can follow.
    func putAway() {
        acting?.cancel()
        if !request.all.isEmpty { handled = (request.all, []) }
        reset()
    }

    /// It was done, and the person has read it.
    func closeQuietly() {
        endRequest()
        reset()
    }
}
