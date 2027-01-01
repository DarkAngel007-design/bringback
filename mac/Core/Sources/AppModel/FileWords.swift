import Foundation

/// A file that fits what the person said.
public struct FoundFile: Equatable, Hashable, Sendable {
    public let url: URL
    public let date: Date
    public var name: String { url.lastPathComponent }

    public init(url: URL, date: Date) {
        self.url = url
        self.date = date
    }
}

public struct FoundFiles: Equatable, Sendable {
    /// The best first.
    public let files: [FoundFile]
    /// False if the words are only somewhere in the text of the files.
    public let isByName: Bool
    /// True if a word in the name is only nearly the same, so the person has to look at it first.
    public let isClose: Bool

    public init(_ files: [FoundFile], isByName: Bool, isClose: Bool = false) {
        self.files = files
        self.isByName = isByName
        self.isClose = isClose
    }

    public static let none = FoundFiles([], isByName: true)
}

/// Turns what somebody calls a file into words to search for, and puts what was found in order.
public enum FileWords {
    /// More than this nobody wants to choose from.
    static let most = 4
    /// They are in no file name, or say only how old it is. The newest comes first anyway.
    private static let empty: Set<String> = [
        "a", "about", "an", "called", "document", "file", "for", "from", "in", "last", "latest", "most", "my", "named",
        "new", "newest", "of", "on", "our", "recent", "that", "the", "this", "to", "with", "your"
    ]

    /// Only letters and digits, so nothing in them can change the search.
    public static func split(_ words: String) -> [String] {
        let all = simple(words)
        let useful = all.filter { !empty.contains($0) }
        return useful.isEmpty ? all : useful
    }

    /// Those with every word in the name. Exactly the name comes first, and then the newest.
    public static func best(_ files: [FoundFile], for words: String) -> [FoundFile] {
        let words = split(words)
        let fitting = files.filter { fits($0.name, words) }
        func isExact(_ file: FoundFile) -> Bool {
            let name = simple(file.url.deletingPathExtension().lastPathComponent)
            return name == words || simple(file.name) == words
        }
        let exact = fitting.filter(isExact)
        return newest(exact.isEmpty ? fitting : exact)
    }

    public static func fits(_ name: String, _ words: String) -> Bool { fits(name, split(words)) }

    private static func fits(_ name: String, _ words: [String]) -> Bool {
        let name = simple(name).joined(separator: " ")
        return words.allSatisfy { name.contains($0) || name.contains(single($0)) }
    }

    /// "Lectur 4 slids" and "Lecture 4 Slides.pdf". Every word has to be there, or nearly.
    public static func isClose(_ name: String, _ words: String) -> Bool {
        let parts = simple(name)
        let all = parts.joined(separator: " ")
        return split(words).allSatisfy { word in
            all.contains(word) || all.contains(single(word))
                || parts.contains { Spelling.isClose(single($0), single(word)) || Spelling.isClose($0, word) }
        }
    }

    public static func newest(_ files: [FoundFile]) -> [FoundFile] {
        Array(files.sorted { $0.date > $1.date }.prefix(most))
    }

    /// "Receipts" also finds "receipt".
    public static func single(_ word: String) -> String {
        word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : word
    }

    private static func simple(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
