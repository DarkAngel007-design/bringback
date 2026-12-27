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

    /// Several can be joined with "and". Nil if even one of them is not clear.
    static func actions(for words: String, apps: [String]) -> [QuickAction]? {
        if let one = action(for: words, apps: apps) { return [one] }
        let parts = words.split(separator: /[\s,]+(?:and then|and|then)\s+/.ignoresCase())
        let actions = parts.compactMap { action(for: String($0), apps: apps) }
        return parts.count > 1 && actions.count == parts.count ? actions : nil
    }

    private static func action(for words: String, apps: [String]) -> QuickAction? {
        let bare = words.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacing(/^(?:please|can you|could you)[\s,]+/, with: "").replacing(/[\s,]+please$/, with: "")
        if bare.wholeMatch(of: /lock (?:the |my |this )?(?:mac|macbook|screen|computer|laptop)/) != nil {
            return .lockMac
        }
        guard let match = bare.wholeMatch(of: /(?:open|launch|start)(?: up)? (?:the )?(.+)/) else { return nil }
        let name = String(match.1)
        // "The Notes app" is Notes, but "What's app" is WhatsApp.
        let short = name.replacing(/\sapp$/, with: "")
        if let app = AppFinder.find(name, in: apps) ?? AppFinder.find(short, in: apps) { return .openApp(app) }
        // Only usual endings, because "report.pdf" is a file.
        let isAddress = name.wholeMatch(of: /(?:[a-z0-9-]+\.)+(?:com|org|net|edu|gov|in|io|dev|ai|co|app)/) != nil
        guard let host = isAddress ? name : sites[name.replacing(" ", with: "")] else { return nil }
        return URL(string: "https://\(host)").map(QuickAction.openLink)
    }
}
