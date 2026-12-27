import AppKit
import AppModel

/// Opens apps and web pages on this Mac, and locks it. None of it needs a permission.
struct MacHands: Hands {
    enum Trouble: Error { case refused }

    let toPhone: @MainActor (String) async -> Bool

    var apps: [String] { Self.places.keys.sorted() }

    func open(app: String) async throws {
        guard let place = Self.places[app] else { throw Trouble.refused }
        try await NSWorkspace.shared.openApplication(at: place, configuration: .init())
    }

    func open(link: URL) throws {
        guard NSWorkspace.shared.open(link) else { throw Trouble.refused }
    }

    func sendToPhone(_ text: String) async -> Bool { await toPhone(text) }

    func lock() { RealMacControls().lock() }

    /// Looked up each time, because apps come and go. Some are in a folder of their own.
    private static var places: [String: URL] {
        let files = FileManager.default
        let folders = ["/System/Applications", "/Applications", "\(NSHomeDirectory())/Applications"]
        func inside(_ folder: URL) -> [URL] {
            (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        }
        let first = folders.flatMap { inside(URL(filePath: $0)) }
        let deeper = first.filter { $0.pathExtension.isEmpty && $0.hasDirectoryPath }.flatMap(inside)
        let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")
        let apps = (first + deeper + [finder]).filter { $0.pathExtension == "app" }
        // The name that the Mac shows, which can differ from the name of the file.
        return Dictionary(apps.map { app in
            let name = files.displayName(atPath: app.path)
            return (name.hasSuffix(".app") ? String(name.dropLast(4)) : name, app)
        }, uniquingKeysWith: { first, _ in first })
    }
}
