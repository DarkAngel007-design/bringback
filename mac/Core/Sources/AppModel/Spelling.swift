import Foundation

/// Forgives typing mistakes and what macOS mishears.
enum Spelling {
    /// Short words that are often typed like this. Only words that mean nothing else.
    private static let typed = [
        "opn": "open", "oepn": "open", "opne": "open", "ope": "open", "lauch": "launch", "ply": "play",
        "pase": "pause", "puase": "pause", "pasue": "pause", "serch": "search", "seach": "search", "lok": "lock",
        "sned": "send", "snd": "send", "volum": "volume", "vol": "volume", "frm": "from", "teh": "the", "n": "and",
        "nd": "and", "pls": "please", "plz": "please", "fone": "phone", "phne": "phone", "thsi": "this",
        "musik": "music", "muzic": "music", "msuic": "music"
    ]

    static func corrected(_ words: String) -> String {
        words.split(separator: " ", omittingEmptySubsequences: false)
            .map { typed[$0.lowercased()] ?? String($0) }.joined(separator: " ")
    }

    /// Whether they are the same word but for a letter or two. Short words are too easy to mix up, and numbers count.
    static func isClose(_ first: String, _ second: String) -> Bool {
        let shorter = min(first.count, second.count)
        guard first != second else { return true }
        guard shorter >= 5, first.allSatisfy(\.isLetter), second.allSatisfy(\.isLetter) else { return false }
        return distance(first, second) <= (shorter >= 8 ? 2 : 1)
    }

    /// How many letters have to be changed, added, left out, or swapped with the next one.
    static func distance(_ first: String, _ second: String) -> Int {
        let (first, second) = (Array(first), Array(second))
        var earlier: [Int] = []
        var last = Array(0...second.count)
        for row in first.indices {
            var now = [row + 1]
            for column in second.indices {
                let change = last[column] + (first[row] == second[column] ? 0 : 1)
                var best = min(change, last[column + 1] + 1, now[column] + 1)
                if row > 0, column > 0, first[row] == second[column - 1], first[row - 1] == second[column] {
                    best = min(best, earlier[column - 1] + 1)
                }
                now.append(best)
            }
            (earlier, last) = (last, now)
        }
        return last[second.count]
    }
}
