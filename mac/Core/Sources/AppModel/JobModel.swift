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
        let plan: AgentPlan
        let sentences: [String]
    }

    public private(set) var screen = Screen.idle

    private let agent: AgentService
    private let results: URL
    private let logger = Logger(subsystem: AppInfo.name, category: "jobs")
    private var files: [URL] = []
    private var job = ""
    private var waiting: Approval?
    private var listening: Task<Void, Never>?

    /// Finished files go into `results`.
    public init(agent: AgentService, results: URL = ReceiveModel.downloads) {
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
        self.files = files
        screen = .ask(files)
    }

    /// The person said what they want.
    public func submit(_ instruction: String) {
        let wish = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .ask = screen, !wish.isEmpty else { return }
        job = "job_" + UUID().uuidString.lowercased()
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

    /// Stops whatever is happening. The files that were dropped stay as they are.
    public func cancel() {
        listening?.cancel()
        waiting = nil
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
            waiting = Approval(plan: plan, sentences: sentences)
            screen = .review(sentences: sentences, unused: unused)
        case .cannotDo(let reason):
            screen = .cannotDo(reason)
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
