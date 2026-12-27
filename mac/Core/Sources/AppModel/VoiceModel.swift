import Core
import Foundation
import Observation
import os

/// A piece of speech, from one pause to the next. While it is not final, it comes again with more words.
public struct Heard: Equatable, Sendable {
    public let text: String
    public let isFinal: Bool

    public init(_ text: String, isFinal: Bool) {
        self.text = text
        self.isFinal = isFinal
    }
}

/// Turns what the microphone hears into words, on this Mac. A test can stand in for it.
@MainActor
public protocol Ears {
    /// False if this version of macOS cannot do it.
    var isAvailable: Bool { get }
    /// Asks for the microphone, if macOS has not done so yet.
    func askForMicrophone() async -> Bool
    /// The microphone is on until the stream ends or is dropped.
    func listen() -> AsyncThrowingStream<Heard, any Error>
}

/// Waits for its name, takes down what the person says next, and shows the agent's plan for it.
///
/// Nothing that was heard is kept or written to the log. Words without the name in front go nowhere.
@MainActor @Observable
public final class VoiceModel {
    public enum Screen: Equatable, Sendable {
        case idle
        /// The name was heard. These are the words since then.
        case hearing(String)
        case planning(String)
        case plan([String])
        /// The next thing that is said is the answer, without the name.
        case question(String)
        case cannotDo(String)
        case failed(Notice)
    }

    /// How long to wait.
    public struct Pauses: Sendable {
        /// After a finished piece of speech, for more.
        var more = Duration.milliseconds(1300)
        /// In the middle of a piece, in case its end never comes.
        var stuck = Duration.seconds(5)
        /// For the first word after the name.
        var first = Duration.seconds(7)
        /// For the answer to a question.
        var answer = Duration.seconds(20)
        /// Before listening again, after the microphone went away.
        var retry = Duration.seconds(3)

        public init() {}
    }

    public private(set) var screen = Screen.idle
    public private(set) var isOn = false
    public private(set) var problem: Notice?
    public var isAvailable: Bool { ears.isAvailable }
    public static var call: String { WakeName.call }

    private static let key = "listensForItsName"
    private let ears: any Ears
    private let agent: AgentService
    private let defaults: UserDefaults
    private let pauses: Pauses
    private let logger = Logger(subsystem: AppInfo.name, category: "voice")
    private var isLocked = false
    private var listening: Task<Void, Never>?
    private var waiting: Task<Void, Never>?
    private var asking: Task<Void, Never>?
    private var job = ""

    /// Finished pieces since the name.
    private var said = ""
    /// The words of the piece that is being said now, and whether the name is in it.
    private var piece = ""
    private var hasName = false
    /// True until the piece that is being said now is final.
    private var isInPiece = false
    /// Set when the person closes the panel in the middle of a piece, so that its end does not open it again.
    private var skipsPiece = false
    /// What was asked before, when these words are the answer to a question.
    private var before = ""

    public init(ears: any Ears, agent: AgentService, defaults: UserDefaults = .standard, pauses: Pauses = Pauses()) {
        self.ears = ears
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

    /// Puts away whatever is on screen, and goes on waiting for the name.
    public func dismiss() {
        skipsPiece = isInPiece
        reset()
    }

    private func reset() {
        waiting?.cancel()
        asking?.cancel()
        (said, piece, hasName, before) = ("", "", false, "")
        screen = .idle
        guard !job.isEmpty else { return }
        let job = job
        self.job = ""
        Task { await agent.cancel(job: job) }
    }

    private func start() {
        isOn = true
        listen()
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
        if let words = WakeName.words(in: heard.text) {
            // Whoever says the name again starts again.
            if !hasName {
                reset()
                logger.info("Heard the name")
            }
            hasName = true
            piece = words
        } else if case .question(let question) = screen {
            before = "\(before) \(question)"
            piece = heard.text
        } else if case .hearing = screen {
            // The name can disappear when macOS changes its mind about a word. The words so far stay.
            if !hasName { piece = heard.text }
        } else {
            return
        }
        let words = join(said, piece)
        screen = .hearing(words)
        if heard.isFinal { (said, piece, hasName) = (words, "", false) }
        wait(words.isEmpty ? pauses.first : heard.isFinal ? pauses.more : pauses.stuck) { $0.finish(words) }
    }

    private func join(_ first: String, _ second: String) -> String {
        [first, second].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Does something after a while, unless something else is heard first.
    private func wait(_ time: Duration, then act: @escaping @MainActor (VoiceModel) -> Void) {
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: time)
            if !Task.isCancelled, let self { act(self) }
        }
    }

    private func finish(_ words: String) {
        guard !words.isEmpty, !WakeName.isGoodbye(words) else { return dismiss() }
        let request = join(before, words)
        skipsPiece = isInPiece
        (said, piece, hasName, before) = ("", "", false, request)
        screen = .planning(words)
        job = "job_" + UUID().uuidString.lowercased()
        asking = Task { [agent, job, logger] in
            let start = ContinuousClock.now
            do {
                for await event in try await agent.ask(job: job, words: request) {
                    guard !Task.isCancelled, job == self.job else { return }
                    logger.info("\(job, privacy: .public) answered after \(start.duration(to: .now))")
                    show(event)
                }
            } catch AgentError.missing {
                screen = .failed(.agentMissing)
            } catch {
                logger.error("Could not ask the agent: \(error)")
                screen = .failed(.noPlan)
            }
        }
    }

    private func show(_ event: AgentEvent) {
        switch event {
        case .planned(_, let sentences, _): screen = .plan(sentences)
        case .question(let question):
            screen = .question(question)
            wait(pauses.answer) { $0.dismiss() }
        case .cannotDo(let reason): screen = .cannotDo(reason)
        case .failed(let message): screen = .failed(Notice(title: "That didn't work", nextStep: message))
        case .crashed: screen = .failed(.noPlan)
        // Spoken requests are only planned for now, so nothing runs.
        case .step, .done: break
        }
    }
}

extension Notice {
    public static let mayNotListen = Notice(
        title: "\(AppInfo.name) can't use the microphone",
        nextStep: "Allow \(AppInfo.name) under Microphone in System Settings, then turn this on again."
    )
    public static let cannotListen = Notice(
        title: "\(AppInfo.name) can't hear anything",
        nextStep: "Check that this Mac has a microphone and is online once, to get Apple's speech model."
    )
    static let noPlan = Notice(title: "The agent stopped", nextStep: "Nothing was done. Say it again to retry.")
}
