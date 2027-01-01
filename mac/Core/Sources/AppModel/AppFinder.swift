import Foundation

/// Finds an app by the name somebody says.
enum AppFinder {
    /// What macOS writes for some names. It takes no hints, so these are put right here.
    private static let heard = [
        "heartsapp": "whatsapp", "watsapp": "whatsapp", "whatsup": "whatsapp", "whatapp": "whatsapp",
        "spotifi": "spotify", "spotif": "spotify", "spotifyi": "spotify", "spotifyif": "spotify",
        "vscode": "visualstudiocode",
        "vs": "visualstudiocode", "versuscode": "visualstudiocode", "vscore": "visualstudiocode",
        "chrome": "googlechrome", "word": "microsoftword", "settings": "systemsettings",
        "preferences": "systemsettings", "telegraph": "telegram", "male": "mail", "nodes": "notes"
    ]

    static func find(_ said: String, in names: [String]) -> String? {
        let words = split(said)
        guard !words.isEmpty else { return nil }
        let joined = words.joined()
        // "What's app" is WhatsApp, so the spaces do not matter.
        if let exact = names.first(where: { split($0).joined() == joined }) { return exact }
        if let other = heard[joined], let app = names.first(where: { split($0).joined() == other }) { return app }
        // "Note" and "photo" are easily heard for Notes and Photos.
        if joined.count >= 4, let app = names.first(where: { split($0).joined() == joined + "s" }) { return app }
        // "Word" is Microsoft Word, but only if no other app could be meant.
        let close = names.filter { Set(words).isSubset(of: split($0)) }
        if close.count == 1 { return close[0] }
        return close.isEmpty ? misheard(joined, in: names) : nil
    }

    static func isExact(_ said: String, _ name: String) -> Bool { split(said).joined() == split(name).joined() }

    /// One wrong letter in six, and only if a single app is that close. Short names are too easy to mix up.
    private static func misheard(_ said: String, in names: [String]) -> String? {
        // "Nots" for Notes: with four letters, only one that was left out, and not the first.
        if said.count == 4 {
            let close = names.map { ($0, split($0).joined()) }.filter { _, real in
                real.count == 5 && real.first == said.first && Spelling.distance(real, said) == 1
            }
            return close.count == 1 ? close[0].0 : nil
        }
        guard said.count >= 5 else { return nil }
        let close = names.filter { name in
            let real = split(name).joined()
            return abs(real.count - said.count) <= 2 && Spelling.distance(real, said) <= max(1, said.count / 6)
        }
        return close.count == 1 ? close[0] : nil
    }

    private static func split(_ name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacing(/['’]/, with: "").split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
}
