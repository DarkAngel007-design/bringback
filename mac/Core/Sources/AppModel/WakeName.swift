import Core
import Foundation

/// Finds "Hey Bringback" in what macOS has understood.
enum WakeName {
    /// The person sees this on the switch.
    static let call = "Hey \(AppInfo.name)"

    /// It counts only where a sentence begins and only with a greeting, because "bring back" are also
    /// ordinary words: "we should bring back the old one" is not for us.
    private static let pattern: NSRegularExpression? = {
        let name = AppInfo.spokenName.split(separator: " ").joined(separator: "[\\s-]*")
        return try? NSRegularExpression(
            pattern: "(?:^|[.?!])\\s*(?:hey|hi|ok|okay)[\\s,.!]+\(name)\\b[\\s,.!?:;-]*", options: .caseInsensitive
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

    /// True for "stop" and the like, which close the panel and ask for nothing.
    static func isGoodbye(_ words: String) -> Bool {
        let bare = words.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        return ["stop", "cancel", "never mind", "nevermind", "nothing", "close", "go away"].contains(bare)
    }
}
