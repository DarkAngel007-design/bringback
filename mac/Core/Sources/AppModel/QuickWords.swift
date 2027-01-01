import Core
import Foundation

/// Understands everyday requests without the model, so that they happen at once.
///
/// It takes only what it is sure about. Everything else goes to the model.
enum QuickWords {
    /// What follows "and", if that is how it begins. Nil otherwise, because then it is not about the last request.
    static func more(_ words: String) -> String? {
        words.wholeMatch(of: /[\s.,]*(?:and then|and|then|also)[\s,]+(.+)/.ignoresCase()).map { String($0.1) }
    }

    /// Whether these go on with a request: "and turn it up", but not "and I did not ask for that". Whoever has only
    /// said "and" so far will say more.
    static func isMore(_ words: String) -> Bool {
        let joint = /(?:(?:and|then|also|plus)\b[\s,.]*)+/
        guard let found = words.prefixMatch(of: joint.ignoresCase()) else { return false }
        let rest = words[found.range.upperBound...].split(separator: " ").prefix(3)
        return rest.isEmpty || rest.contains { $0.firstMatch(of: verb) != nil }
    }

    /// Several can follow each other. Nil if even one of them is not clear.
    ///
    /// Whether there is a file with such a name is not known yet. If there is none, the model has to look at it.
    static func steps(for words: String, apps: [String]) -> [DeviceStep]? {
        let (steps, rest) = begin(words, apps: apps)
        return rest == nil && !steps.isEmpty ? steps.withPlayers : nil
    }

    /// The clear steps that a longer request begins with, and the words after them, for the model.
    ///
    /// Nil if the whole has to be looked at first: the person changes their mind, or something is only for later.
    static func start(of words: String, apps: [String]) -> (steps: [DeviceStep], rest: String)? {
        guard words.firstMatch(of: doubts) == nil else { return nil }
        let (steps, rest) = begin(words, apps: apps)
        // "It" is something in the first part, and a file has to be found first.
        guard let rest, !steps.isEmpty, rest.firstMatch(of: /\b(?:it|its|them|that|this|there)\b/.ignoresCase()) == nil,
              steps.allSatisfy({ if case .quick(let action) = $0 { action != .lockMac } else { false } })
        else { return nil }
        return (steps.withPlayers, rest)
    }

    nonisolated(unsafe) static let doubts = Regex<Substring>.doubts
    private nonisolated(unsafe) static let verb =
        #/
            \b(?:open|launch|start|play|resume|pause|stop|skip|next|previous|turn|set|mute|unmute|lock|put|send|
            share|copy|get|search|google|look|find|show|quit|close|exit|add|make|tell|write|remind|take|email|
            call|delete|louder|quieter|volume)\b
        /#
            .ignoresCase()

    private static func browserRequest(_ words: String) -> String {
        guard let address = words.wholeMatch(of: /open ([a-z0-9-]+) dot (org|com|net|edu|io|dev|app)/.ignoresCase())
        else { return words }
        return "open " + address.1 + "." + address.2
    }

    private static func isSearch(_ words: String) -> Bool {
        words.firstMatch(of: /\b(?:search|google|look|find|show)\b/.ignoresCase()) != nil
    }

    /// In a search, "in India" or "with cream" belongs to what is searched for, so only real browsers count.
    private static func isBrowser(_ name: String, apps: [String]) -> Bool {
        let name = name.lowercased()
        if name.hasSuffix(" browser") { return true }
        if ["safari", "firefox", "chrome", "google chrome", "chromium", "dia", "daya"].contains(name) { return true }
        // Ordinary words too, so they have to be on this Mac.
        let others = [
            "arc", "brave", "edge", "microsoft edge", "opera", "vivaldi", "orion", "zen", "tor", "comet", "duckduckgo"
        ]
        guard others.contains(name), let last = name.split(separator: " ").last else { return false }
        return apps.contains { $0.lowercased().split(separator: " ").contains(last) }
    }

    private static func begin(_ words: String, apps: [String]) -> (steps: [DeviceStep], rest: String?) {
        // Before anything else, because a text can contain whatever it wants.
        if let text = PassedOn.text(in: words) { return ([.quick(.textToPhone(text))], nil) }
        if [DeviceStep].requiresPlanning(words) { return ([], words) }
        let normalized = words.lowercased().replacing(
            #/^(?:in (?:my |the )?current browser,? )?(?:open|go to) (youtube|google) and (?:then )?search for /#
        ) { "search " + String($0.1) + " for " }
        let command = normalized == words.lowercased() ? words : normalized
        // Speech can merge the preposition and browser after an address.
        var navigation = command.replacing(/\sindaya(?=[.?!]?$)/.ignoresCase(), with: " in Dia")
        // "India" can be a search term. Only interpret it after a complete spoken domain.
        if let address = command.wholeMatch(of: #/
            open\s([a-z0-9-]+(?:[.]|\sdot\s)(?:org|com|net|edu|io|dev|app))[.,]?\sindia[.?!]?
        /#.ignoresCase()) {
            navigation = "open " + address.1 + " in Dia"
        }
        if let named = navigation.wholeMatch(of: /(.+) (?:in|using|with) ([\w -]{2,40})[.?!]?/.ignoresCase()),
           !["google", "youtube", "the web", "the internet", "my browser", "the browser"]
               .contains(named.2.lowercased()),
           !isSearch(String(named.1)) || isBrowser(String(named.2), apps: apps),
           let actions = Phrase(
               browserRequest(String(named.1).trimmingCharacters(in: .punctuationCharacters)), id: "f1", apps: apps
           ).steps,
           case .quick(.openLink(let url)) = actions.first, actions.count == 1,
           url.scheme == "https", url.host() != nil {
            let name = String(named.2)
            let browser = name.lowercased() == "daya" && !apps.contains("Daya") ? "Dia" : name
            return ([.quick(.browser(url, browser))], nil)
        }
        var parts = split(Spelling.corrected(command))
        // A word or two before the first request is a hesitation, but never "no" or "don't".
        if parts.count > 1, parts[0].split(separator: " ").count <= 2, parts[0].firstMatch(of: doubts) == nil,
           parts[0].firstMatch(of: verb) == nil { parts.removeFirst() }
        var steps: [DeviceStep] = []
        for (number, part) in parts.enumerated() {
            guard let more = Phrase(part, id: "f\(number + 1)", apps: apps).steps else {
                return (steps, parts[number...].joined(separator: " and "))
            }
            steps += more
        }
        return (steps, nil)
    }

    /// A new part begins only where a verb follows, so "search for cats and dogs" stays one. People also breathe
    /// between two requests in place of saying "and", and then macOS writes a full stop.
    static func split(_ words: String) -> [String] {
        words.replacing(Regex<Substring>.joint) { _ in "\n" }.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) }
            // "Um. Open Spotify."
            .filter { $0.wholeMatch(of: #/
                (?:um+|uh+|okay|ok|so|well|yeah|yes|hey|please|hi|and|then)?
            /#.ignoresCase()) == nil }
    }

    /// True if the last word shows that the sentence goes on: "open Spotify and", "put the".
    static func isUnfinished(_ words: String) -> Bool {
        words.lowercased().firstMatch(
            of: #/
                \b(?:and|then|also|or|the|a|an|my|to|on|in|for|with|from|of|at|by|about|please|um|uh|put|open|
                play|send|search|find|called|named|is|if|when)[\s.,…]*$
            /#
        ) != nil
    }

    /// True if an app with a longer name may be meant, as with "open Google", and a breath later "Chrome".
    static func mayGrow(_ steps: [DeviceStep], said words: String, apps: [String]) -> Bool {
        guard let last = split(words).last?.lowercased().split(separator: " ").last, steps.last?.opens == true else {
            return false
        }
        return apps.contains { app in
            let parts = app.lowercased().split(separator: " ")
            guard parts.count > 1, parts[0] == last else { return false }
            return steps.last != .quick(.openApp(app))
        }
    }
}

extension DeviceStep {
    fileprivate var opens: Bool {
        switch self {
        case .quick(.openApp), .quick(.openLink), .openFile: true
        default: false
        }
    }
}

extension Regex where Output == Substring {
    /// Where one request ends and the next begins.
    fileprivate static var joint: Regex {
        #/
            [\s,.;!?]*(?:[\s,.;!?](?:and\sthen|and\salso|after\sthat|and|then|also|plus)|
            [,.;!?])[\s,]+(?=(?:please\s|just\s|um\s|uh\s)*(?:open|launch|start|play|resume|pause|stop|skip|
            next|previous|turn|set|mute|unmute|lock|put|send|share|copy|get|search|google|look|find|show|quit|
            close|exit|add|make|tell|write|remind|take|email|call|delete|create|increase|decrease|raise|lower|
            go|bring)\b)
        /#
            .ignoresCase()
    }

    /// A change of mind, another time, or a condition.
    fileprivate static var doubts: Regex {
        #/
            \b(?:no|not|don['’]?t|wait|sorry|actually|instead|rather|i\smean|scratch\sthat|tonight|tomorrow|
            later|when|whenever|once|until|every|if|unless|before|after\s(?!that\b)\w+|at\s\d+|
            in\s\w+\s(?:minute|hour|day)s?)\b
        /#
            .ignoresCase()
    }
}
