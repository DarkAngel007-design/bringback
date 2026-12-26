import AppModel
import Core
import SwiftUI

@main
struct BringbackApp: App {
    @State private var pairing = PairingModel(store: KeychainStore())

    var body: some Scene {
        MenuBarExtra {
            PanelView(pairing: pairing)
        } label: {
            Image(systemName: "tray.and.arrow.down")
                .accessibilityLabel(AppInfo.name)
        }
        .menuBarExtraStyle(.window)
    }
}
