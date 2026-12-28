import AppKit
import AppModel
import Core
import SwiftUI

extension NotchNeighbour {
    /// Finds another app whose window would catch what is dropped at the notch of this screen.
    ///
    /// macOS tells the place, the level and the owner of a window without any permission. It does not tell what
    /// is in it, and that is not needed.
    @MainActor static func find(on screen: NSScreen) -> NotchNeighbour? {
        let point = NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 10)
        var number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        // From the front to the back. There are never many windows on top of each other here.
        for _ in 0..<8 {
            guard number > 0, let window = Window(number), window.level >= NSWindow.Level.statusBar.rawValue else {
                return nil
            }
            if let found = window.neighbour(on: screen) { return found }
            number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: number)
        }
        return nil
    }

    private struct Window {
        let pid: pid_t
        let level: Int
        let frame: CGRect

        init?(_ number: Int) {
            let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]]
            guard let info = list?.first, let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let level = info[kCGWindowLayer as String] as? Int,
                  let place = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: place), let first = NSScreen.screens.first
            else { return nil }
            self.pid = pid
            self.level = level
            // Windows are listed from the top of the first screen, and AppKit counts from its bottom.
            frame = CGRect(
                x: bounds.minX, y: first.frame.maxY - bounds.maxY, width: bounds.width, height: bounds.height
            )
        }

        /// Nil for our own window, for macOS itself, and for what only happens to lie there, such as an overlay
        /// for the whole screen.
        @MainActor func neighbour(on screen: NSScreen) -> NotchNeighbour? {
            guard pid != ProcessInfo.processInfo.processIdentifier,
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier?.hasPrefix("com.apple.") != true,
                  frame.maxY >= screen.frame.maxY - 4, frame.width < screen.frame.width * 0.9
            else { return nil }
            return NotchNeighbour(pid: pid, name: app.localizedName ?? "Another app", level: level, frame: frame)
        }
    }
}

/// Shown in the panel while another app is at the notch: who gets the files that are dropped there.
struct NotchShareRow: View {
    let share: NotchShare

    var body: some View {
        if let other = share.neighbour {
            HStack {
                Image(systemName: "rectangle.topthird.inset.filled")
                    .foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Notch").font(.callout)
                    Text("\(other.name) uses it too").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Menu(share.choice.title) {
                    Picker("When you drag a file", selection: Binding { share.choice } set: { share.choice = $0 }) {
                        ForEach(NotchShare.Choice.allCases, id: \.self) { Text($0.title) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    // The other app can still save its work, or say no.
                    Button("Quit \(other.name)") { NSRunningApplication(processIdentifier: other.pid)?.terminate() }
                }
                .fixedSize()
            }
            .controlSize(.small)
            .help("Where \(AppInfo.name) opens while you drag a file.")
        }
    }
}

private extension NotchShare.Choice {
    var title: String {
        switch self {
        case .beside: "Open beside it"
        case .onTop: "Open on top"
        }
    }
}
