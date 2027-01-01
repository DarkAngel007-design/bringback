import Core
import Foundation
import RegexBuilder

/// Finds "Hey Bringback" in what macOS has understood.
public enum WakeName {
    /// The person sees this on the switch.
    static let call = "Hey \(AppInfo.name)"

    private static let name = AppInfo.spokenName.split(separator: " ").joined(separator: "[\\s-]*")
    /// What follows when somebody only talks about the app, or about something else that comes back.
    private static let ordinary = "\\s+(?:the|my|our|your|his|her|their|its|an?|that|this|those|these|some|all"
        + "|it|him|them|everything|is|was|has|had|does|did|will|would|should|(?:is|was|does|did|has|wo)n['’]?t)\\b"
    /// How a request begins.
    private static let request = "(?:please|open|launch|start|put|send|share|lock|find|show|add|get|make|search|remind"
        + "|play|copy|write|call|tell|turn|close|pause|stop|resume|continue|skip|next|previous|mute|unmute|volume"
        + "|louder|quieter|set|quit|google|look|what|how|(?:can|could|will|would) you)\\b"

    /// It counts only where a sentence begins and only with a greeting, because "bring back" are also
    /// ordinary words: "we should bring back the old one" is not for us.
    private static let called = "(?:^|[.?!])\\s*hey[\\s,.!]+\(name)\\b"

    /// macOS sometimes hears "Okay", "Here", "He'd" or nothing in place of "Hey". People say all of that in ordinary
    /// sentences too, and so it counts only if a request follows.
    private static let misheard = "(?:(?:^|[.?!])\\s*(?:hi|ok|okay)|^\\s*(?:here|hay|he|he['’]?d|hate|a|eh))[\\s,.!]+"
        + "\(name)\\b(?=[\\s,.!?:;-]*\(request))|^\\s*\(name)\\s*(?=[,.!?:;-]+\\s*\(request))"

    /// Or if nothing at all follows. While somebody still talks, nobody knows that.
    private static let alone = "^\\s*(?:hi|ok|okay|here|hay|eh)[\\s,.!]+\(name)(?=[\\s,.!?]*$)"

    /// While music or a film plays, there is no beginning of a sentence. The request after it makes up for that.
    private static let within = "\\bhey[\\s,.!]+\(name)\\b(?=[\\s,.!?:;-]*\(request))"

    private static let during = pattern("(?:\(called)(?!\(ordinary))|\(misheard)|\(within))[\\s,.!?:;-]*")
    private static let afterwards = pattern(
        "(?:\(called)(?!\(ordinary))|\(misheard)|\(within)|\(alone))[\\s,.!?:;-]*"
    )
    private static let another = pattern("\(called)\(ordinary)")

    private static func pattern(_ text: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: text, options: .caseInsensitive)
    }

    /// What was said after the name, which can be nothing yet. Nil if the name was not said. Unless it `isFinal`, more
    /// words are coming.
    static func words(in text: String, isFinal: Bool = true) -> String? {
        let all = NSRange(text.startIndex..., in: text)
        // The last one, because who calls twice means the second time.
        guard let found = (isFinal ? afterwards : during)?.matches(in: text, range: all).last,
              let place = Range(found.range, in: text)
        else { return nil }
        return text[place.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether somebody has called, so that it is worth to go on listening.
    public static func isCall(_ text: String) -> Bool { words(in: text) != nil }

    /// True if it sounded like the name at first, and the next word shows that it was another sentence.
    static func isAnother(_ text: String) -> Bool {
        another?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// True if the person did not mean to ask for anything: "never mind", "sorry, not you", "nothing".
    ///
    /// Only for a few words, and never if they also ask for something: "never mind, open Mail" is a request.
    static func isGoodbye(_ words: String) -> Bool {
        let bare = words.lowercased().replacing("’", with: "'")
        guard bare.split(separator: " ").count <= 9, !bare.contains(asks) else { return false }
        return bare.contains(takesBack) || bare.wholeMatch(of: only) != nil
    }

    /// "Open Notes, never mind, open Mail" is about Mail. What follows has to be a request, because "never mind the
    /// time" takes nothing back.
    static func afterTakingBack(_ words: String) -> String {
        guard let found = words.matches(of: back).last else { return words }
        let rest = words[found.range.upperBound...]
        return rest.lowercased().prefixMatch(of: asks) == nil ? words : String(rest)
    }

    private nonisolated(unsafe) static let back =
        #/
            (?:^|[\s,.])(?:no,?\s)?(?:never\s?mind|forget\s(?:it|that)|cancel\s(?:it|that)|
            scratch\sthat)[\s,.!]+(?:(?:just|and|but|please)\s+)*
        /#
            .ignoresCase()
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
