import Foundation

/// What the Mac does right away when the person says it, without showing a plan first.
///
/// Code decides this, never the model. Everything here is harmless and easy to put right: nothing is
/// changed or deleted, and nothing reaches anyone else. All other steps wait for a yes. See decision 065.
public enum QuickAction: Equatable, Sendable {
    case openApp(String)
    case openLink(URL)
    /// To the person's own phone.
    case textToPhone(String)
    case lockMac
    case mac(MacAction)

    /// More than this at once is worth a look first.
    static let most = 5

    init?(tool: String, args: [String: Any]) {
        switch tool {
        case "open_app":
            guard let name = args["name"] as? String, !name.isEmpty else { return nil }
            self = .openApp(name)
        case "open_link":
            // Only web pages. Other links can start programs or open files.
            guard let text = args["url"] as? String, let link = URL(string: text),
                  ["http", "https"].contains(link.scheme?.lowercased()), link.host()?.isEmpty == false
            else { return nil }
            self = .openLink(link)
        case "text_to_phone":
            guard let text = args["text"] as? String, !text.isEmpty else { return nil }
            self = .textToPhone(text)
        case "lock_mac": self = .lockMac
        default:
            guard let action = MacAction(tool: tool, args: args) else { return nil }
            self = .mac(action)
        }
    }
}

/// One step of a spoken request, as the Mac app does it.
public enum DeviceStep: Equatable, Sendable {
    case quick(QuickAction)
    /// Looks for a file by words from its name. Later steps name it by this ID.
    case find(id: String, words: String)
    case openFile(String)
    /// The file leaves this Mac, so it always waits for a yes.
    case fileToPhone(String)
}

extension [DeviceStep] {
    /// "Open Spotify and play" means Spotify, and not whatever player this Mac would take.
    public var withPlayers: [DeviceStep] {
        var player: MacAction.Player?
        return map { step in
            switch step {
            case .quick(.openApp(let name)):
                player = MacAction.Player(rawValue: name) ?? player
                return step
            case .quick(.mac(.media(let wish, nil))): return .quick(.mac(.media(wish, player)))
            default: return step
            }
        }
    }

    /// Whether the person has to say yes first. `words` are what they said if a model has made these steps, and nil if
    /// code has. See decision 065.
    public func needsYes(after words: String?) -> Bool {
        // "Lock the Mac at 11 tonight" is not for now, and the model does not always notice.
        let time = /\b(?:tonight|tomorrow|later|at \d+|in \w+ (?:minute|hour|day)s?)\b/
        let condition = /\b(?:when|until|every|if|unless|after|before)\b/
        if let words = words?.lowercased(), words.contains(time) || words.contains(condition) { return true }
        return count { if case .find = $0 { false } else { true } } > QuickAction.most || contains { step in
            switch step {
            case .fileToPhone: true
            case .quick(.openLink(let link)): words.map { !Self.names(link, $0) } ?? false
            default: false
            }
        }
    }

    /// Models make up web addresses. "Open YouTube" may open youtube.com at once, but no page nobody has named.
    private static func names(_ link: URL, _ words: String) -> Bool {
        func letters(_ text: some StringProtocol) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let parts = (link.host() ?? "").split(separator: ".")
        // The part that is bought, such as "wikipedia" in en.wikipedia.org. Short ones could be in any sentence.
        guard let site = parts.dropLast().last(where: { !["co", "com", "ac", "gov", "org"].contains($0) }) else {
            return false
        }
        return site.count > 2 && letters(words).contains(letters(site))
    }
}

extension AgentPlan {
    /// The steps, if the app can do every one of them. Nil if even one is not possible yet.
    public var deviceSteps: [DeviceStep]? {
        guard let plan = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let steps = plan["steps"] as? [[String: Any]], !steps.isEmpty
        else { return nil }
        var found: Set<String> = []
        var all: [DeviceStep] = []
        for step in steps {
            guard let tool = step["tool"] as? String else { return nil }
            let args = step["args"] as? [String: Any] ?? [:]
            // Only a file that an earlier step has found, and never a path from the model.
            let source = (step["inputs"] as? [String])?.first.flatMap { found.contains($0) ? $0 : nil }
            switch tool {
            case "find_file":
                guard let id = step["id"] as? String, let words = args["words"] as? String else { return nil }
                found.insert(id)
                all.append(.find(id: id, words: words))
            case "open_file":
                guard let source else { return nil }
                all.append(.openFile(source))
            case "file_to_phone":
                guard let source else { return nil }
                all.append(.fileToPhone(source))
            default:
                guard let action = QuickAction(tool: tool, args: args) else { return nil }
                all.append(.quick(action))
            }
        }
        return all
    }
}
