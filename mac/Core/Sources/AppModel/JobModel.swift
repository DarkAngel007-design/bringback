import Core
import Foundation
import Observation
import os

/// One job for the agent, from dropping the files to the finished result.
@MainActor @Observable
public final class JobModel {
    public enum Screen: Equatable, Sendable {
        case idle
        /// Waiting for the person to say what should happen with these files.
        case ask([URL])
        case planning(String)
        case review(sentences: [String], unused: [String])
        case running(sentence: String, step: Int, total: Int)
        case done([URL], remarks: [String])
        case cannotDo(String)
        case failed(Notice)
    }

    private struct Approval {
        let id = "plan_" + UUID().uuidString.lowercased()
        let plan: AgentPlan
        let sentences: [String]
    }

    public private(set) var screen = Screen.idle { didSet { if screen != oldValue { onNews?(news) } } }
    /// Told whenever something about the job changes, for the phone.
    public var onNews: (@MainActor (JobNews?) -> Void)?

    private let agent: AgentService
    private let results: URL
    private let logger = Logger(subsystem: AppInfo.name, category: "jobs")
    private var files: [URL] = []
    private var job = ""
    private var waiting: Approval?
    /// The plan that waits or runs, and what the person asked for.
    private var planID: String?
    public private(set) var wish = ""
    private var sentences: [String] = []
    private var listening: Task<Void, Never>?

    /// Finished files go into `results`.
    public init(agent: AgentService, results: URL = ReceiveModel.downloads,
                choice: @escaping () -> BrainChoice? = { .standard }) {
        self.choice = choice
        self.agent = agent
        self.results = results
    }

    /// True while a job needs the notch, so that new files do not push it away.
    public var isBusy: Bool {
        switch screen {
        case .planning, .review, .running: true
        case .idle, .ask, .done, .cannotDo, .failed: false
        }
    }

    /// The person dropped files for the agent.
    public func drop(_ files: [URL]) {
        guard !isBusy, !files.isEmpty else { return }
        (self.files, wish, unplanned) = (files, "", nil)
        screen = .ask(files)
    }

    /// The person wants to say it in other words. The plan that waited is gone, also on the phone.
    public func change() {
        switch screen {
        case .planning, .review, .cannotDo, .failed: break
        case .idle, .ask, .running, .done: return
        }
        guard !files.isEmpty else { return }
        listening?.cancel()
        waiting = nil
        screen = .ask(files)
        let job = job
        Task {
            await agent.cancel(job: job)
            cleanUp(job)
        }
    }

    /// The person said what they want.
    public func submit(_ instruction: String) {
        let wish = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .ask = screen, !wish.isEmpty else { return }
        guard let choice = choice() else {
            (self.wish, unplanned) = (wish, wish)
            onUnchosen?()
            return
        }
        planner = choice
        job = "job_" + UUID().uuidString.lowercased()
        self.wish = wish
        planID = nil
        sentences = []
        screen = .planning(wish)
        listen { [agent, job, files] in try await agent.plan(job: job, instruction: wish, files: files) }
    }

    /// The person approved the plan on screen. Exactly that plan runs.
    public func approve() {
        guard case .review = screen, let approved = waiting else { return }
        waiting = nil
        screen = .running(sentence: approved.sentences[0], step: 1, total: approved.sentences.count)
        let folder = Self.folder(of: job)
        listen(sentences: approved.sentences) { [agent, job, files] in
            try await agent.run(job: job, plan: approved.plan, files: files, folder: folder)
        }
    }

    /// Another model is about to be used. What the old one planned is gone, and a question about files stays.
    public func stopPlanning() {
        if case .ask = screen { return }
        cancel()
    }

    /// The person has chosen a model. The job that waited for it is planned now.
    public func goOn() {
        guard let wish = unplanned else { return }
        unplanned = nil
        submit(wish)
    }

    /// The person has answered on the phone. Returns false unless this is the plan that waits.
    public func decide(_ plan: String, isApproved: Bool) -> Bool {
        guard case .review = screen, waiting?.id == plan else { return false }
        if isApproved { approve() } else { cancel() }
        return true
    }

    /// The model that the agent uses. Nil until the person has chosen one, and nothing is planned before that.
    private let choice: () -> BrainChoice?
    /// The person has to choose a model first. What they typed stays where it is.
    public var onUnchosen: (@MainActor () -> Void)?
    private var unplanned: String?
    /// The model that made the plan on screen.
    public private(set) var planner: BrainChoice?

    private var news: JobNews? {
        func with(_ state: JobNews.State, step: Int? = nil, reason: String? = nil) -> JobNews {
            JobNews(
                job: job, state: state, step: step, wish: wish, plan: planID, steps: sentences, reason: reason,
                model: planner?.model ?? "", isCloud: planner?.isCloud ?? false
            )
        }
        return switch screen {
        case .idle, .ask: nil
        case .planning: with(.planning)
        case .review: with(.awaitingApproval)
        case .running(_, let step, _): with(.running, step: step)
        case .done: with(.done)
        case .cannotDo(let reason): with(.failed, reason: reason)
        case .failed(let notice): with(.failed, reason: "\(notice.title). \(notice.nextStep)")
        }
    }

    /// Stops whatever is happening. The files that were dropped stay as they are.
    public func cancel() {
        listening?.cancel()
        (waiting, unplanned) = (nil, nil)
        screen = .idle
        let job = job
        Task {
            await agent.cancel(job: job)
            cleanUp(job)
        }
    }

    private static func folder(of job: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "\(AppInfo.name) jobs/\(job)", directoryHint: .isDirectory)
    }

    private func cleanUp(_ job: String) {
        let folder = Self.folder(of: job)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            logger.error("Could not remove the folder of a job: \(error)")
        }
    }

    private func listen(
        sentences: [String] = [], to ask: @escaping @Sendable () async throws -> AsyncStream<AgentEvent>
    ) {
        listening?.cancel()
        let job = job
        listening = Task {
            do {
                for await event in try await ask() {
                    // Cancelled, or a newer job has begun.
                    guard !Task.isCancelled, job == self.job else { return }
                    show(event, sentences: sentences)
                }
            } catch AgentError.missing {
                screen = .failed(.agentMissing)
            } catch {
                logger.error("Could not ask the agent: \(error)")
                screen = .failed(.agentCrashed)
            }
        }
    }

    private func show(_ event: AgentEvent, sentences: [String]) {
        switch event {
        case .planned(let plan, let sentences, let unused):
            let approval = Approval(plan: plan, sentences: sentences)
            waiting = approval
            planID = approval.id
            self.sentences = sentences
            screen = .review(sentences: sentences, unused: unused)
        // It asks only about spoken words, and never about files.
        case .cannotDo(let reason), .question(let reason):
            screen = .cannotDo(reason)
        case .nothing: screen = .idle
        case .step(let number):
            guard sentences.indices.contains(number) else { return }
            screen = .running(sentence: sentences[number], step: number + 1, total: sentences.count)
        case .done(let made, let remarks):
            deliver(made, remarks: remarks)
        case .failed(let message):
            screen = .failed(Notice(title: "That didn't work", nextStep: message))
            cleanUp(job)
        case .crashed:
            screen = .failed(.agentCrashed)
            cleanUp(job)
        }
    }

    /// Moves the results to where the person finds them. Only files from the job's own folder count.
    private func deliver(_ made: [URL], remarks: [String]) {
        defer { cleanUp(job) }
        let folder = Self.folder(of: job).resolvingSymlinksInPath().path + "/"
        do {
            try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)
            let delivered = try made.map { file in
                let real = file.resolvingSymlinksInPath()
                guard real.path.hasPrefix(folder) else { throw CocoaError(.fileReadNoPermission) }
                return try FileMover.move(real, to: results, named: file.lastPathComponent)
            }
            screen = .done(delivered, remarks: remarks)
        } catch {
            logger.error("Could not save the results: \(error)")
            screen = .failed(.resultNotSaved)
        }
    }
}

extension Notice {
    static let agentMissing = Notice(
        title: "The agent isn't installed", nextStep: "This version of \(AppInfo.name) can only exchange files."
    )
    static let agentCrashed = Notice(
        title: "The agent stopped", nextStep: "Your files are unchanged. Drop them again to retry."
    )
    static let resultNotSaved = Notice(
        title: "The result couldn't be saved",
        nextStep: "Allow \(AppInfo.name) to use the Downloads folder in System Settings, then try again."
    )
}
