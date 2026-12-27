import AppKit
import os

/// Opens what macOS shows for several fingers, and closes it again the next time.
///
/// macOS stops its own Mission Control app when another app starts the program inside it. The Dock, which
/// really does all this, takes a message instead. Apple does not document it, so without it an app is opened in
/// the regular way.
@MainActor
enum MissionControl {
    enum Part: String {
        case allWindows = "com.apple.expose.awake"
        case appWindows = "com.apple.expose.front.awake"
        case desktop = "com.apple.showdesktop.awake"
        case apps = "com.apple.launchpad.toggle"
    }

    private static let logger = Logger(subsystem: "Bringback", category: "control")

    private typealias Send = @convention(c) (CFString, Int32) -> Int32

    private static let tellDock: Send? = {
        let services = "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices"
        guard let library = dlopen(services, RTLD_NOW), let found = dlsym(library, "CoreDockSendNotification")
        else { return nil }
        return unsafeBitCast(found, to: Send.self)
    }()

    static func open(_ part: Part) {
        if let tellDock, tellDock(part.rawValue as CFString, 0) == 0 { return }
        logger.error("The Dock did not take the message")
        // The grid of all apps has had two names. For the other two there is no app.
        let names = part == .apps ? ["Apps", "Launchpad"] : ["Mission Control"]
        let app = names.map { URL(filePath: "/System/Applications/\($0).app") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let app else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init()) { [logger] _, error in
            if let error { logger.error("Could not open it as an app either: \(error)") }
        }
    }
}
