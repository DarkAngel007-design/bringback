import AppKit
import AppModel
import Core
import SwiftUI

/// Where files from the phone go, in the panel. The person can pick any folder, also on another disk.
struct FolderRow: View {
    let receiving: ReceiveModel

    var body: some View {
        HStack {
            Image(systemName: receiving.isFolderAway ? "folder.badge.questionmark" : "folder")
                .foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Received files").font(.callout)
                Text(text).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Menu("Change") {
                Button("Choose Folder…", action: pick)
                Button("Show in Finder") { NSWorkspace.shared.open(receiving.place) }
                if receiving.chosen != nil {
                    Divider()
                    Button("Use Downloads Again") { receiving.keep(in: nil) }
                }
            }
            .fixedSize()
        }
        .controlSize(.small)
        .help(receiving.place.path)
    }

    private var text: String {
        guard let chosen = receiving.chosen else { return "\(AppInfo.name), in Downloads" }
        let name = FileManager.default.displayName(atPath: chosen.path)
        return receiving.isFolderAway ? "“\(name)” isn't there right now, so they go to Downloads" : name
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = receiving.place
        panel.prompt = "Keep Files Here"
        panel.message = "Files from your phone go here from now on. Those that you already have stay where they are."
        NSApp.activate()
        panel.begin { [receiving] answer in
            if answer == .OK, let folder = panel.url { receiving.keep(in: folder) }
        }
    }
}
