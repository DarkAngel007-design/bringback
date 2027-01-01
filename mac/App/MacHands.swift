import AppKit
import AppModel
import Core

/// Opens apps, web pages and documents on this Mac, and locks it. Only the documents need a permission.
struct MacHands: Hands {
    enum Trouble: Error { case refused }

    let textToPhone: @MainActor (String) async -> Bool
    let fileToPhone: @MainActor (URL) -> Void
    private let files = MacFiles()

    init(textToPhone: @escaping @MainActor (String) async -> Bool, fileToPhone: @escaping @MainActor (URL) -> Void) {
        self.textToPhone = textToPhone
        self.fileToPhone = fileToPhone
    }

    var apps: [String] { Self.places.keys.sorted() }

    func open(app: String) async throws {
        guard let place = Self.places[app] else { throw Trouble.refused }
        try await NSWorkspace.shared.openApplication(at: place, configuration: .init())
    }

    func open(link: URL) throws {
        guard NSWorkspace.shared.open(link) else { throw Trouble.refused }
    }

    func sendToPhone(_ text: String) async -> Bool { await textToPhone(text) }

    func lock() { RealMacControls().lock() }

    func perform(_ action: MacAction) async throws -> String {
        let controls = RealMacControls()
        switch action {
        case .media(let wish, let player):
            let player = try await MusicPlayer.tell(wish, player: player)
            return MacAction.media(wish, player).sentence
        case .volume(let wish): return try Self.change(wish, of: controls)
        case .folder(let folder):
            guard let place = Self.place(of: folder), NSWorkspace.shared.open(place) else { throw Trouble.refused }
        case .quit(let app):
            guard let place = Self.places[app] else { throw Trouble.refused }
            // Politely, so that it can still ask whether to save something.
            let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL == place }
            guard !running.isEmpty else { return "\(app) isn't open" }
            running.forEach { $0.terminate() }
        case .searchSpotify(let words):
            // The words cannot become anything but a search.
            guard let words = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
                  let link = URL(string: "spotify:search:\(words)"), NSWorkspace.shared.open(link)
            else { throw Trouble.refused }
        case .battery:
            guard let battery = controls.battery else { return "This Mac has no battery" }
            return "Battery \(battery.level)%\(battery.isCharging ? ", charging" : "")"
        case .displayOff: controls.turnDisplayOff()
        }
        return action.sentence
    }

    private static func change(_ wish: MacAction.VolumeWish, of controls: RealMacControls) throws -> String {
        switch wish {
        case .mute, .unmute:
            guard controls.isMuted != nil else { throw HandsTrouble(.noVolume) }
            controls.isMuted = wish == .mute
            return MacAction.volume(wish).sentence
        case .set, .change:
            guard let now = controls.volume, let level = wish.level(from: now) else { throw HandsTrouble(.noVolume) }
            controls.volume = level
            return "Volume \(level)%"
        }
    }

    private static func place(of folder: MacAction.Folder) -> URL? {
        switch folder {
        case .downloads: .downloadsDirectory
        case .documents: .documentsDirectory
        case .desktop: .desktopDirectory
        case .pictures: .picturesDirectory
        case .movies: .moviesDirectory
        case .home: .homeDirectory
        case .trash: .trashDirectory
        }
    }

    func find(_ words: String) async -> FoundFiles { await files.find(words) }

    func open(file: URL) throws {
        guard MacFiles.mayUse(file), NSWorkspace.shared.open(file) else { throw Trouble.refused }
    }

    func sendToPhone(file: URL) throws {
        guard MacFiles.mayUse(file) else { throw Trouble.refused }
        fileToPhone(file)
    }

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
