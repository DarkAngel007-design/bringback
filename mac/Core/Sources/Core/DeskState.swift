import Foundation

/// What the phone shows as large buttons, so that nobody has to hit something tiny. See
/// `protocol/schemas/desk.state.schema.json`.
public struct DeskState: Codable, Equatable, Sendable {
    public struct App: Codable, Equatable, Sendable {
        public let id: Int
        public let name: String
        public let front: Bool
        /// A small PNG.
        public let icon: Data?

        public init(id: Int, name: String, front: Bool, icon: Data?) {
            self.id = id
            self.name = name
            self.front = front
            self.icon = icon
        }
    }

    public struct Item: Codable, Equatable, Sendable {
        public let title: String
        /// Where it is: the number of the menu, then of the item in it, and so on.
        public let path: [Int]
        public let enabled: Bool
        public let keys: String?
        public let checked: Bool?
        public let items: [Item]?

        public init(
            title: String, path: [Int], enabled: Bool, keys: String? = nil, checked: Bool? = nil, items: [Item]? = nil
        ) {
            self.title = title
            self.path = path
            self.enabled = enabled
            self.keys = keys
            self.checked = checked
            self.items = items
        }
    }

    /// The name of the app in front.
    public let app: String
    public let apps: [App]?
    public let menus: [Item]?

    public init(app: String, apps: [App]? = nil, menus: [Item]? = nil) {
        self.app = app
        self.apps = apps
        self.menus = menus
    }
}

public enum DeskMessage: Equatable, Sendable {
    case apps, menus
    case open(app: Int)
    case choose(path: [Int], title: String)

    /// Refuses anything the schemas refuse.
    init?(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              Set(object.keys) == ["v", "type", "id", "body"], object["v"] as? Int == 1,
              let id = object["id"] as? String, FileOffer.isID(id, prefix: "msg_"),
              let body = object["body"] as? [String: Any]
        else { return nil }
        switch (object["type"] as? String, Set(body.keys)) {
        case ("desk.ask", ["want"]):
            switch body["want"] as? String {
            case "apps": self = .apps
            case "menus": self = .menus
            default: return nil
            }
        case ("desk.do", ["app"]):
            guard let app = body["app"] as? Int, app > 0 else { return nil }
            self = .open(app: app)
        case ("desk.do", ["path", "title"]):
            guard let path = body["path"] as? [Int], (1...4).contains(path.count),
                  path.allSatisfy({ (0...1000).contains($0) }), let title = body["title"] as? String, !title.isEmpty
            else { return nil }
            self = .choose(path: path, title: title)
        default: return nil
        }
    }
}
