import Foundation

@MainActor
public struct AppMemory {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var enabled: Bool {
        get { defaults.bool(forKey: "rememberApp") }
        nonmutating set { defaults.set(newValue, forKey: "rememberApp") }
    }

    public var last: String? { defaults.string(forKey: "lastOpenedApp") }

    public func remember(_ app: String) {
        if enabled { defaults.set(app, forKey: "lastOpenedApp") }
    }

    public func forget() { defaults.removeObject(forKey: "lastOpenedApp") }

    func resolve(_ words: String, apps: [String]) -> String? {
        let phrase = words.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard enabled, ["open it again", "reopen it", "open the last app", "open that app again"].contains(phrase),
              let last, apps.contains(last) else { return nil }
        return last
    }
}
