import AppModel
import Core
import SwiftUI

/// The panel under the menu bar icon.
struct PanelView: View {
    let pairing: PairingModel
    let sending: SendModel
    let receiving: ReceiveModel
    let presence: PresenceModel
    let network: NetworkAccess

    var body: some View {
        VStack(spacing: 16) {
            header
            PairingView(pairing: pairing, isHere: presence.isHere)
            SendingView(sending: sending)
            ReceivedView(files: receiving.recent)
            if network.isBlocked { blocked }
        }
        .padding(16)
        .frame(width: 300)
        // Tries again if the Keychain could not be read when the app opened.
        .task { await pairing.load() }
    }

    private var blocked: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("macOS is blocking the local network, so your phone and this Mac can't find each other.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Open Settings") { NSWorkspace.shared.open(.localNetworkSettings) }.controlSize(.small)
        }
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
