import AppModel
import Core
import SwiftUI

/// The panel under the menu bar icon.
struct PanelView: View {
    let pairing: PairingModel
    let sending: SendModel

    var body: some View {
        VStack(spacing: 16) {
            header
            PairingView(pairing: pairing)
            SendingView(sending: sending)
        }
        .padding(16)
        .frame(width: 300)
        // Tries again if the Keychain could not be read when the app opened.
        .task { await pairing.load() }
        .onChange(of: pairing.pair?.phone) { sending.phoneChanged() }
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
