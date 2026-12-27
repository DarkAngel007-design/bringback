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
        default: return nil
        }
    }
}

extension AgentPlan {
    /// The steps, if the Mac may do every one of them right away. Nil if even one needs a yes.
    public var quickActions: [QuickAction]? {
        guard let plan = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let steps = plan["steps"] as? [[String: Any]], !steps.isEmpty, steps.count <= QuickAction.most
        else { return nil }
        let actions = steps.compactMap { step in
            (step["tool"] as? String).flatMap { QuickAction(tool: $0, args: step["args"] as? [String: Any] ?? [:]) }
        }
        return actions.count == steps.count ? actions : nil
    }
}
