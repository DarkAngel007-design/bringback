import Foundation

public enum AgentError: Error, Equatable {
    /// This version of the app has no agent, or it was moved.
    case missing
}

/// Runs the agent as a program of its own and talks to it.
///
/// The two exchange lines of JSON through pipes. Nothing else can connect to a pipe, so there is no
/// port or socket to protect. If the agent crashes, the app goes on, and starts it again when it is
/// needed next. When the app ends, the pipe closes and the agent ends too.
public actor AgentService {
    /// How to start the agent.
    public struct Program: Sendable {
        let executable: URL
        let arguments: [String]
        let folder: URL

        public init(executable: URL, arguments: [String], folder: URL) {
            self.executable = executable
            self.arguments = arguments
            self.folder = folder
        }

        /// The agent in a folder that holds this repository, set up with `uv sync`.
        public static func inRepository(_ folder: URL) -> Program {
            Program(
                executable: folder.appending(path: ".venv/bin/python"), arguments: ["-m", "agent.service"],
                folder: folder
            )
        }
    }

    private struct Running {
        let process: Process
        let input: FileHandle
    }

    private let environment: @Sendable () throws -> [String: String]
    private let program: Program?
    private let log: @Sendable (String) -> Void
    private var running: Running?
    private var jobs: [String: AsyncStream<AgentEvent>.Continuation] = [:]

    /// Without a `program`, every job fails with `AgentError.missing`.
    public init(
        program: Program?, environment: @escaping @Sendable () throws -> [String: String] = { [:] },
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.environment = environment
        self.program = program
        self.log = log
    }

    /// Asks for a plan. The stream ends after the answer.
    public func plan(job: String, instruction: String, files: [URL]) throws -> AsyncStream<AgentEvent> {
        try ask(.plan(job: job, instruction: instruction, files: files), about: job)
    }

    /// Asks for a plan for what the person said, without any files. The stream ends after the answer.
    public func ask(job: String, words: String) throws -> AsyncStream<AgentEvent> {
        try ask(.ask(job: job, words: words), about: job)
    }

    /// Starts the program if it does not run yet, which takes a second or two.
    public func startEarly() throws { if running == nil { _ = try start() } }

    /// The person is about to ask for something, so the model should be loaded. There is no answer.
    public func warm() throws {
        let line = try AgentRequest.warm(job: "job_warm").line()
        try (running ?? start()).input.write(contentsOf: line)
    }

    /// Runs a plan that the person approved. The files must be the ones it was made for.
    public func run(job: String, plan: AgentPlan, files: [URL], folder: URL) throws -> AsyncStream<AgentEvent> {
        try ask(.run(job: job, plan: plan, files: files, folder: folder), about: job)
    }

    public func cancel(job: String) {
        jobs.removeValue(forKey: job)?.finish()
        // If the agent is gone, there is nothing left to cancel.
        guard let running, let line = try? AgentRequest.cancel(job: job).line() else { return }
        try? running.input.write(contentsOf: line)
    }

    private func ask(_ request: AgentRequest, about job: String) throws -> AsyncStream<AgentEvent> {
        let line = try request.line()
        let (events, continuation) = AsyncStream<AgentEvent>.makeStream()
        let running = try running ?? start()
        jobs.removeValue(forKey: job)?.finish()
        jobs[job] = continuation
        do {
            try running.input.write(contentsOf: line)
        } catch {
            // It ended a moment ago, and that is about to be reported.
            log("Could not reach the agent: \(error)")
        }
        return events
    }

    public func reloadConfiguration() {
        guard let running else { return }
        running.process.terminate()
        ended(running.process)
    }

    private func start() throws -> Running {
        guard let program, FileManager.default.isExecutableFile(atPath: program.executable.path) else {
            throw AgentError.missing
        }
        let process = Process()
        process.executableURL = program.executable
        process.arguments = program.arguments
        process.currentDirectoryURL = program.folder
        // Only what it needs. Anything else in our surroundings is none of its business.
        let ours = ProcessInfo.processInfo.environment
        process.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "PYTHONUTF8": "1"]
            .merging(ours.filter { ["HOME", "TMPDIR", "USER"].contains($0.key) }) { mine, _ in mine }

        process.environment?.merge(try environment()) { _, selected in selected }
        let (input, output, errors) = (Pipe(), Pipe(), Pipe())
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, errors)
        // Writing to a program that has just ended must be an error, and not end the app as well.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let (lines, send) = AsyncStream<Data>.makeStream()
        let splitter = LineSplitter { send.yield($0) }
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                send.finish()
            } else {
                splitter.add(data)
            }
        }
        // It must be read, or the agent would stop once the pipe is full.
        errors.fileHandleForReading.readabilityHandler = { [log] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else if let text = String(data: data, encoding: .utf8) {
                log("Agent: \(text.trimmingCharacters(in: .newlines))")
            }
        }
        try process.run()
        let running = Running(process: process, input: input.fileHandleForWriting)
        self.running = running
        Task {
            for await line in lines { receive(line) }
            ended(process)
        }
        return running
    }

    private func receive(_ line: Data) {
        guard let (job, event) = AgentEvent.read(line) else { return log("The agent said something unknown") }
        guard let listener = jobs[job] else { return }
        listener.yield(event)
        if case .step = event { return }
        jobs.removeValue(forKey: job)?.finish()
    }

    private func ended(_ process: Process) {
        guard running?.process === process else { return }
        running = nil
        log("The agent ended")
        for listener in jobs.values {
            listener.yield(.crashed)
            listener.finish()
        }
        jobs = [:]
    }
}

/// Puts pieces of output together into lines.
private final class LineSplitter: @unchecked Sendable {
    private let lock = NSLock()
    private var rest = Data()
    private let found: @Sendable (Data) -> Void

    init(found: @escaping @Sendable (Data) -> Void) { self.found = found }

    func add(_ data: Data) {
        lock.withLock {
            rest.append(data)
            while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                found(Data(rest[rest.startIndex..<end]))
                rest = Data(rest[(end + 1)...])
            }
        }
    }
}
