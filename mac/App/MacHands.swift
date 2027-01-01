import AppKit
import AppModel
import Core
import UniformTypeIdentifiers

/// Opens apps, web pages and documents on this Mac, and locks it. Only the documents need a permission.
struct MacHands: Hands {
    enum Trouble: Error { case refused }

    /// Returns what went wrong.
    let calendarToPhone: @MainActor (SentText) async -> Notice?
    let textToPhone: @MainActor (String) async -> Bool
    let fileToPhone: @MainActor (URL) -> Void
    private let files = MacFiles()

    init(
        calendarToPhone: @escaping @MainActor (SentText) async -> Notice?,
        textToPhone: @escaping @MainActor (String) async -> Bool, fileToPhone: @escaping @MainActor (URL) -> Void
    ) {
        self.calendarToPhone = calendarToPhone
        self.textToPhone = textToPhone
        self.fileToPhone = fileToPhone
    }

    var apps: [String] { Self.places.keys.sorted() }

    func open(app: String) async throws {
        guard let place = Self.places[app] else { throw Trouble.refused }
        try await NSWorkspace.shared.openApplication(at: place, configuration: .init())
    }

    func open(link: URL, browser: String) async throws {
        let workspace = NSWorkspace.shared
        let handlers = workspace.urlsForApplications(toOpen: link)
        let matches = handlers.filter { url in
            let name = url.deletingPathExtension().lastPathComponent
            return name.caseInsensitiveCompare(browser) == .orderedSame
                || (browser.lowercased() == "chrome" && name == "Google Chrome")
        }
        guard matches.count == 1 else { throw Trouble.refused }
        try await workspace.open([link], withApplicationAt: matches[0], configuration: .init())
    }

    func open(link: URL) throws {
        let workspace = NSWorkspace.shared
        let browsers = workspace.urlsForApplications(toOpen: link)
        if let active = workspace.frontmostApplication?.bundleURL, browsers.contains(active),
           active.lastPathComponent != "Safari.app", ["http", "https"].contains(link.scheme ?? "") {
            workspace.open([link], withApplicationAt: active, configuration: .init()) { _, error in
                if let error { Task { @MainActor in Question.tell(error) } }
            }
            return
        }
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
        case .surface(let control): return try await SurfaceDriver.run(control)
        case .draft(let gmail, let recipient, let subject, let body):
            return try Self.openDraft(gmail: gmail, to: recipient, subject: subject, body: body)
        case .calendar(let title, let day, let time):
            guard let event = SentText(calendar: title, day: day, time: time) else { throw Trouble.refused }
            if let trouble = await calendarToPhone(event) { throw HandsTrouble(trouble) }
            return "Review the calendar entry on your phone"
        case .sendSelectedPhoto: return try await sendSelectedPhoto()
        case .battery:
            guard let battery = controls.battery else { return "This Mac has no battery" }
            return "Battery \(battery.level)%\(battery.isCharging ? ", charging" : "")"
        case .displayOff: controls.turnDisplayOff()
        }
        return action.sentence
    }

    private static func openDraft(gmail: Bool, to recipient: String, subject: String, body: String) throws -> String {
        var compose = URLComponents()
        compose.scheme = gmail ? "https" : "mailto"
        if gmail { compose.host = "mail.google.com" }
        compose.path = gmail ? "/mail/" : recipient
        var fields = gmail ? [URLQueryItem(name: "view", value: "cm"), .init(name: "to", value: recipient)] : []
        fields.append(.init(name: gmail ? "su" : "subject", value: subject))
        fields.append(.init(name: "body", value: body))
        compose.queryItems = fields
        guard let url = compose.url, NSWorkspace.shared.open(url) else { throw Trouble.refused }
        return "Draft opened for you"
    }

    private func sendSelectedPhoto() async throws -> String {
        let file: URL
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder",
           let path = NSAppleScript(source: """
               tell application "Finder"
                   if (count of selection) is 1 then return POSIX path of (item 1 of (selection) as alias)
               end tell
               """)?.executeAndReturnError(nil).stringValue, path.hasPrefix("/"),
           Self.isPhoto(URL(filePath: path)) {
            file = URL(filePath: path)
        } else {
            let panel = NSOpenPanel()
            panel.message = "Which photo should I send to your phone?"
            panel.allowedContentTypes = [.image]
            guard await panel.begin() == .OK, let selected = panel.url else { throw CancellationError() }
            file = selected
        }
        try Task.checkCancellation()
        guard Self.isPhoto(file) else { throw Trouble.refused }
        fileToPhone(file)
        return "Photo queued for your phone"
    }

    private static func isPhoto(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey, .isSymbolicLinkKey])
        else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
            && values.contentType?.conforms(to: .image) == true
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
