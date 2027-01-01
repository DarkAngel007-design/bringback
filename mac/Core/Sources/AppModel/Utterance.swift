import Foundation

/// Decides which sound belongs to one request, and when it is time to read it.
///
/// macOS is good at a whole sentence and bad at pieces of one: after a breath, it once made "......" out of "and
/// play the music". So the sound of a request is kept, and read again from its beginning each time. See decision 089.
public struct Utterance: Sendable {
    public struct Step: Equatable, Sendable {
        /// Forget the sound so far. A new one begins.
        public var isNew = false
        /// Keep the last `Utterance.tail` seconds of it all the same. It was cut in the middle of a sound.
        public var keepsTail = false
        /// Whether this piece of sound belongs to it. If not, keep it for `SpeechGate.lead`.
        public var isPart = false
        public var read = Read.nothing
    }

    public enum Read: Equatable, Sendable {
        case nothing
        /// The person is still talking, so it is only for the screen.
        case soFar
        /// The person has paused.
        case pause
    }

    /// How often it is read while somebody talks, in seconds.
    static let often = 0.35
    /// Somebody who has called may think for so long. Otherwise a sentence is over at once.
    static let patience = 3.0
    static let short = 0.5
    /// Music and films never pause, so without the name, only the last few seconds count.
    static let untilName = 5.0
    public static let tail = 2.0
    static let longest = 45.0

    /// Counts up with every new one.
    public private(set) var number = 0
    /// Whether the name was in it.
    public var isCalled = false
    private var gate = SpeechGate()
    private var isOpen = false
    private var length = 0.0
    private var unread = 0.0
    private var quiet = 0.0

    public init() {}

    /// The next sound begins a new one, also in the middle of a word.
    public mutating func close() { isOpen = false }

    /// `level` is how loud a piece of sound is, from 0 to 1, and `seconds` how long it is.
    public mutating func hear(_ level: Float, seconds: Double) -> Step {
        var step = Step()
        let decision = gate.hear(level, seconds: seconds)
        if decision == .hold {
            quiet += seconds
            if isOpen, quiet >= (isCalled ? Self.patience : Self.short) { isOpen = false }
            return step
        }
        // Nobody asks for something for so long.
        if isOpen, length >= (isCalled ? Self.longest : Self.untilName) { (isOpen, step.keepsTail) = (false, true) }
        if !isOpen {
            (isOpen, isCalled) = (true, false)
            if step.keepsTail { length = Self.tail } else { (length, unread) = (0, 0) }
            number += 1
            step.isNew = true
        }
        step.isPart = true
        quiet = 0
        length += seconds
        unread += seconds
        if decision == .end {
            (step.read, unread) = (.pause, 0)
        } else if unread >= Self.often {
            (step.read, unread) = (.soFar, 0)
        }
        return step
    }
}

/// Puts the words of one request together.
struct RequestWords {
    private var before = ""
    private var piece = ""
    private var part: Int?
    private var isOver = true
    /// Whether the name is in the piece that is being said now.
    private(set) var hasName = false

    var all: String { join(before, piece) }

    /// The same sound again, with more words or the same.
    func continues(_ heard: Heard) -> Bool { heard.part == nil ? !isOver : heard.part == part }

    /// These come after the name, so nothing before them counts.
    mutating func call(_ words: String, _ heard: Heard) {
        (before, piece, hasName) = ("", words, true)
        (part, isOver) = (heard.part, heard.isFinal)
    }

    /// A piece without the name.
    mutating func add(_ words: String, _ heard: Heard) {
        if !continues(heard) { (before, hasName) = (all, false) }
        if !hasName { piece = words }
        (part, isOver) = (heard.part, heard.isFinal)
    }

    mutating func clear() { (before, piece) = ("", "") }

    /// Only letters count, because macOS changes its mind about commas and capitals.
    static func isSame(_ first: String, _ second: String) -> Bool { letters(first) == letters(second) }

    /// What came after `first`, or nil if `words` do not begin with it.
    static func tail(of words: String, after first: String) -> String? {
        let (all, known) = (letters(words), letters(first))
        return all.count > known.count && all.starts(with: known) ? all[known.count...].joined(separator: " ") : nil
    }

    private static func letters(_ words: String) -> [String] {
        words.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

func join(_ first: String, _ second: String) -> String {
    [first, second].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
}
