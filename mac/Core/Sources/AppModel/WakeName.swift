import Core
import Foundation
import RegexBuilder

/// Finds "Hey Bringback" in what macOS has understood.
enum WakeName {
    /// The person sees this on the switch.
    static let call = "Hey \(AppInfo.name)"

    /// It counts only where a sentence begins and only with a greeting, because "bring back" are also
    /// ordinary words: "we should bring back the old one" is not for us.
    ///
    /// macOS sometimes hears "Here", "He'd" or nothing in place of "Hey". That counts only as the very first thing
    /// somebody says, and without a greeting only if a pause follows.
    private static let pattern: NSRegularExpression? = {
        let name = AppInfo.spokenName.split(separator: " ").joined(separator: "[\\s-]*")
        let greeting = "(?:^|[.?!])\\s*(?:hey|hi|ok|okay)[\\s,.!]+\(name)\\b"
        let misheard = "^\\s*(?:here|hay|he|he['’]?d|hate|a|eh)[\\s,.!]+\(name)\\b"
        let bare = "^\\s*\(name)(?=\\s*(?:[,.!?]|$))"
        return try? NSRegularExpression(
            pattern: "(?:\(greeting)|\(misheard)|\(bare))[\\s,.!?:;-]*", options: .caseInsensitive
        )
    }()

    /// What was said after the name, which can be nothing yet. Nil if the name was not said.
    static func words(in text: String) -> String? {
        let all = NSRange(text.startIndex..., in: text)
        // The last one, because who calls twice means the second time.
        guard let found = pattern?.matches(in: text, range: all).last, let place = Range(found.range, in: text) else {
            return nil
        }
        return text[place.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True if the person did not mean to ask for anything: "never mind", "sorry, not you", "nothing".
    ///
    /// Only for a few words, and never if they also ask for something: "never mind, open Mail" is a request.
    static func isGoodbye(_ words: String) -> Bool {
        let bare = words.lowercased().replacing("’", with: "'")
        guard bare.split(separator: " ").count <= 9, !bare.contains(asks) else { return false }
        return bare.contains(takesBack) || bare.wholeMatch(of: only) != nil
    }

    private nonisolated(unsafe) static let asks =
        /\b(?:open|launch|start|put|send|share|lock|find|show|add|get|make|search|remind|play|copy)\b/
    private nonisolated(unsafe) static let takesBack = Regex {
        Anchor.wordBoundary
        ChoiceOf {
            /never ?mind/
            /nothing/
            /forget (?:it|that|about it)/
            /leave it/
            /ignore (?:it|that|me)/
            /(?:not|wasn't|isn't|weren't) (?:\w+ )?(?:to |for |with )?(?:you|meant)/
            /didn't (?:mean|call|say|want)/
            /(?:by|a) (?:mistake|accident)/
            /(?:wrong|missed) call/
            /go (?:away|back to sleep)/
            /(?:not|no) (?:now|thanks|thank you)/
            /shut up/
        }
        Anchor.wordBoundary
    }
    /// These count only if there is nothing else.
    private nonisolated(unsafe) static let only =
        /(?:(?:no|nope|stop|cancel|close|quit|sorry|oh|okay|ok|bye|thanks|thank you|it's (?:okay|fine)|um|uh)[\s.,!]*)+/
}
