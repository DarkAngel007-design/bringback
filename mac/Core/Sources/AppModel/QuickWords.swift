import Core
import Foundation

/// Finds an app by the name somebody says.
enum AppFinder {
    static func find(_ said: String, in names: [String]) -> String? {
        let words = split(said)
        guard !words.isEmpty else { return nil }
        // "What's app" is WhatsApp, so the spaces do not matter.
        if let exact = names.first(where: { split($0).joined() == words.joined() }) { return exact }
        // "Word" is Microsoft Word, but only if no other app could be meant.
        let close = names.filter { Set(words).isSubset(of: split($0)) }
        return close.count == 1 ? close[0] : nil
    }

    private static func split(_ name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacing(/['’]/, with: "").split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
}

/// Understands the simplest requests without the model, so that they happen at once.
///
/// It takes only a whole sentence that it is sure about. Everything else goes to the model.
enum QuickWords {
    /// Sites that people call by name. An app with the same name comes first.
    private static let sites = [
        "youtube": "www.youtube.com", "gmail": "mail.google.com", "google": "www.google.com",
        "github": "github.com", "wikipedia": "www.wikipedia.org", "linkedin": "www.linkedin.com",
        "instagram": "www.instagram.com", "netflix": "www.netflix.com", "reddit": "www.reddit.com"
    ]

    /// What follows "and", if that is how it begins. Nil otherwise, because then it is not about the last request.
    static func more(_ words: String) -> String? {
        words.wholeMatch(of: /[\s.,]*(?:and then|and|then|also)[\s,]+(.+)/.ignoresCase()).map { String($0.1) }
    }

    /// Several can be joined with "and". Nil if even one of them is not clear.
    ///
    /// Whether there is a file with such a name is not known yet. If there is none, the model has to look at it.
    static func steps(for words: String, apps: [String]) -> [DeviceStep]? {
        if let one = steps(for: words, id: "f1", apps: apps) { return one }
        let parts = words.split(separator: /[\s,]+(?:and then|and|then)\s+/.ignoresCase())
        let steps = parts.enumerated().compactMap { steps(for: String($1), id: "f\($0 + 1)", apps: apps) }
        return parts.count > 1 && steps.count == parts.count ? steps.flatMap { $0 } : nil
    }

    private static func steps(for words: String, id: String, apps: [String]) -> [DeviceStep]? {
        let bare = words.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacing(/^(?:please|can you|could you)[\s,]+/, with: "").replacing(/[\s,]+please$/, with: "")
        if bare.wholeMatch(of: /lock (?:the |my |this )?(?:mac|mack|map|macbook|screen|computer|laptop)/) != nil {
            return [.quick(.lockMac)]
        }
        if let match = bare.wholeMatch(of: /(?:put|send|share|copy|get) (.+?) (?:on|to|onto) (?:my |the )?phone/) {
            return file(String(match.1)).map { [.find(id: id, words: $0), .fileToPhone(id)] }
        }
        guard let match = bare.wholeMatch(of: /(?:open|launch|start)(?: up)? (?:the |my )?(.+)/) else { return nil }
        let name = String(match.1)
        if let action = open(name, apps: apps) { return [.quick(action)] }
        return file(name).map { [.find(id: id, words: $0), .openFile(id)] }
    }

    private static func open(_ name: String, apps: [String]) -> QuickAction? {
        // "The Notes app" is Notes, but "What's app" is WhatsApp.
        let short = name.replacing(/\sapp$/, with: "")
        if let app = AppFinder.find(name, in: apps) ?? AppFinder.find(short, in: apps) { return .openApp(app) }
        // Only usual endings, because "report.pdf" is a file.
        let isAddress = name.wholeMatch(of: /(?:[a-z0-9-]+\.)+(?:com|org|net|edu|gov|in|io|dev|ai|co|app)/) != nil
        guard let host = isAddress ? name : sites[name.replacing(" ", with: "")] else { return nil }
        return URL(string: "https://\(host)").map(QuickAction.openLink)
    }

    /// Nil for what cannot be the name of one file. "The word milk" and "this" are a text, not a file.
    private static func file(_ name: String) -> String? {
        let text = /^(?:the )?(?:word|words|text|message|link|this|that|it|all|some)\b/
        let isOther = name.contains(",") || name.firstMatch(of: text) != nil
            || name.firstMatch(of: /\b(?:and|or|then)\b/) != nil
        return isOther || name.count > 60 || FileWords.split(name).allSatisfy { $0.count < 3 } ? nil : name
    }
}
