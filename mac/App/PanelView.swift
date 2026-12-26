import AppModel
import Core
import SwiftUI

/// The panel under the menu bar icon.
struct PanelView: View {
    let pairing: PairingModel

    var body: some View {
        VStack(spacing: 16) {
            header
            PairingView(pairing: pairing)
        }
        .padding(16)
        .frame(width: 300)
        // Loads when the panel first opens, so any Keychain question appears while the person is looking.
        .task { await pairing.load() }
    }

    private var header: some View {
        HStack {
            Text(AppInfo.name).font(.headline)
            Spacer()
            Menu {
                Button("Quit \(AppInfo.name)") { NSApplication.shared.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
        }
    }
}
