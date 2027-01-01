import Core
import Foundation

/// What somebody has said so far. It comes again with more words, also after a pause.
public struct Heard: Equatable, Sendable {
    public let text: String
    /// Whether the person has paused.
    public let isFinal: Bool
    /// The same number means the same speech, from its beginning. Without one, a piece ends with a pause.
    public let part: Int?

    public init(_ text: String, isFinal: Bool, part: Int? = nil) {
        self.text = text
        self.isFinal = isFinal
        self.part = part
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
    /// The request is done. Whatever is said next is something new, and needs the name again.
    func requestIsOver()
}

/// Something that did not work, with words for the person.
public struct HandsTrouble: Error {
    public let notice: Notice
    public init(_ notice: Notice) { self.notice = notice }
}

/// Does on this Mac what the person has asked for. A test can stand in for it.
@MainActor
public protocol Hands {
    /// The names of the apps on this Mac.
    var apps: [String] { get }
    /// One of `apps`.
    func open(app: String) async throws
    func open(link: URL, browser: String) async throws
    func open(link: URL) throws
    /// Says by itself whether it arrived.
    func sendToPhone(_ text: String) async -> Bool
    func lock()
    /// Returns what the person should read, such as "Battery 80%".
    func perform(_ action: MacAction) async throws -> String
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
    /// The model that made this plan. Nil if code understood the words, and no model has seen them.
    public var planner: BrainChoice?

    /// What will happen, in words. Code writes them from the steps, and so they are true.
    public var sentences: [String] {
        steps.compactMap { step in
            switch step {
            case .find: nil
            case .quick(.openApp(let name)): "Open \(name)"
            case .quick(.browser(let link, let app)): "Open \(link.absoluteString) in \(app)"
            case .quick(.openLink(let link)): "Open \(link.absoluteString)"
            case .quick(.textToPhone(let text)): "Put “\(text)” on your phone"
            case .quick(.lockMac): "Lock the Mac"
            case .quick(.mac(let action)): action.sentence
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
    static func didNotWork(_ action: MacAction) -> Notice {
        Notice(title: "“\(action.sentence)” didn't work", nextStep: "Try it once yourself, and then say it again.")
    }
    public static func mayNotControl(_ app: String) -> Notice {
        Notice(
            title: "\(AppInfo.name) may not control \(app)",
            nextStep: "Allow it in System Settings, under Privacy & Security, Automation. Then say it again."
        )
    }
    public static let noVolume = Notice(
        title: "These speakers have no volume here",
        nextStep: "Turn it up or down on the speakers or the screen themselves."
    )
    public static let noPlayer = Notice(
        title: "I found no music app", nextStep: "Open Spotify or Music once, and then say it again."
    )
    public static func nothingToPlay(_ app: String) -> Notice {
        Notice(
            title: "\(app) has nothing to play",
            nextStep: "Play something there once. After that, I can go on with it."
        )
    }
    public static let noModel = Notice(
        title: "Choose a model first", nextStep: "This request needs one. Choose it in the window, and I go on."
    )
    static let noPlan = Notice(title: "The agent stopped", nextStep: "Nothing was done. Say it again to retry.")
}

extension Notice {
    public static func automationStopped(_ reason: String) -> Notice {
        Notice(title: "Stopped at this step", nextStep: reason)
    }
}
