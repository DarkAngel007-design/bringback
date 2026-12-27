import AppKit
import os

/// Opens what macOS shows for several fingers. It is an app of the system, so no shortcut has to be set for it.
@MainActor
enum MissionControl {
    enum Part: String {
        case desktop = "1"
        case appWindows = "2"
    }

    private static let logger = Logger(subsystem: "Bringback", category: "control")

    /// All windows, or only this part.
    static func open(_ part: Part? = nil) {
        let show = Process()
        show.executableURL = URL(
            filePath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control"
        )
        show.arguments = part.map { [$0.rawValue] } ?? []
        do {
            try show.run()
        } catch {
            logger.error("Could not open Mission Control: \(error)")
        }
    }

    /// The grid of all apps. It has had two names.
    static func openApps() {
        let app = ["Apps", "Launchpad"].map { URL(filePath: "/System/Applications/\($0).app") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let app else { return logger.error("There is no app that shows all apps") }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}
