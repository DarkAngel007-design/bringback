@testable import AppModel
import Core
import Foundation

/// Stands in for the microphone.
@MainActor final class FakeEars: Ears {
    var isAvailable = true
    var isAllowed = true
    private(set) var isListening = false
    private(set) var starts = 0
    private(set) var requestsOver = 0
    func requestIsOver() { requestsOver += 1 }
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

    /// As the app does it: one request from its beginning, also after a pause.
    func goOn(_ text: String, part: Int, isPause: Bool = true) {
        speech?.yield(Heard(text, isFinal: isPause, part: part))
    }

    func begin(_ text: String) { speech?.yield(Heard(text, isFinal: false)) }
    func end(_ text: String) { speech?.yield(Heard(text, isFinal: true)) }
    func fail() { speech?.finish(throwing: CocoaError(.fileNoSuchFile)) }
}

/// Stands in for the Mac, and writes down what it was asked to do.
@MainActor final class FakeHands: Hands {
    struct Refused: Error {}

    let apps = ["Mail", "Microsoft Word", "Spotify"]
    var isWorking = true
    private(set) var did: [String] = []

    private func work(_ what: String) throws {
        guard isWorking else { throw Refused() }
        did.append(what)
    }

    func open(app: String) async throws { try work("open \(app)") }
    func open(link: URL, browser: String) async throws { try work("open \(link) in \(browser)") }
    func open(link: URL) throws { try work("open \(link)") }
    func sendToPhone(_ text: String) async -> Bool { (try? work("send \(text)")) != nil }
    func lock() { try? work("lock") }
    func perform(_ action: MacAction) async throws -> String {
        // A player needs a moment, and somebody may go on talking meanwhile.
        try await Task.sleep(for: takes)
        try work(action.sentence)
        return action.sentence
    }
    var takes = Duration.zero

    /// The files of this Mac.
    var files: [FoundFile] = []
    var textOf: FoundFile?
    func find(_ words: String) async -> FoundFiles {
        let named = FileWords.best(files, for: words)
        guard named.isEmpty, let textOf else { return FoundFiles(named, isByName: true) }
        return FoundFiles([textOf], isByName: false)
    }
    func open(file: URL) throws { try work("open \(file.lastPathComponent)") }
    func sendToPhone(file: URL) throws { try work("send \(file.lastPathComponent)") }
}

/// One of the app's waits takes as long as the test says, and all others as long as they really take.
@MainActor final class HeldTime {
    let held: Duration
    private var open: [CheckedContinuation<Void, Never>] = []
    var waits: Int { open.count }

    init(_ held: Duration) { self.held = held }

    func sleep(_ time: Duration) async {
        guard time == held else {
            try? await Task.sleep(for: time)
            return
        }
        await withCheckedContinuation { open.append($0) }
    }

    /// Ends that wait, and lets the app do what it does then.
    func end(_ wait: Int) async {
        open[wait].resume()
        try? await Task.sleep(for: .milliseconds(50))
    }
}
