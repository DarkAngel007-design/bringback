import Core
import Foundation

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

/// Does on this Mac what the person has asked for. A test can stand in for it.
@MainActor
public protocol Hands {
    /// The names of the apps on this Mac.
    var apps: [String] { get }
    /// One of `apps`.
    func open(app: String) async throws
    func open(link: URL) throws
    /// Says by itself whether it arrived.
    func sendToPhone(_ text: String) async -> Bool
    func lock()
    /// The person's own documents, by words from their names.
    func find(_ words: String) async -> FoundFiles
    /// Both throw if the file is not where such files are, or is of a kind that is not opened.
    func open(file: URL) throws
    func sendToPhone(file: URL) throws
}

/// A request that waits for the person: to say yes, to choose between files, or both.
public struct VoiceReview: Equatable, Sendable {
    public struct Choice: Equatable, Sendable, Identifiable {
        public let id: String
        public let words: String
        public let files: [FoundFile]
        public internal(set) var chosen: FoundFile
    }

    public let steps: [DeviceStep]
    public internal(set) var choices: [Choice]
    public let needsYes: Bool

    /// What will happen, in words. Code writes them from the steps, and so they are true.
    public var sentences: [String] {
        steps.compactMap { step in
            switch step {
            case .find: nil
            case .quick(.openApp(let name)): "Open \(name)"
            case .quick(.openLink(let link)): "Open \(link.absoluteString)"
            case .quick(.textToPhone(let text)): "Put “\(text)” on your phone"
            case .quick(.lockMac): "Lock the Mac"
            case .openFile(let id): "Open “\(name(id))”"
            case .fileToPhone(let id): "Put “\(name(id))” on your phone"
            }
        }
    }

    func file(_ id: String) -> URL? { choices.first { $0.id == id }?.chosen.url }
    private func name(_ id: String) -> String { choices.first { $0.id == id }?.chosen.name ?? "" }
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
    static func noFile(_ words: String) -> Notice {
        Notice(
            title: "I found no file for “\(words)”",
            nextStep: "I looked in Desktop, Documents and Downloads. Try other words from its name."
        )
    }
    static func noApp(_ name: String) -> Notice {
        Notice(title: "I can't find “\(name)”", nextStep: "Say the app's name as this Mac shows it.")
    }
    static func didNotOpen(_ name: String) -> Notice {
        Notice(title: "\(name) didn't open", nextStep: "Try to open it yourself, to see what macOS says.")
    }
    static let noPlan = Notice(title: "The agent stopped", nextStep: "Nothing was done. Say it again to retry.")
}
