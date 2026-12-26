import AppModel
import Core
import SwiftUI

@main
struct BringbackApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            PanelView(pairing: delegate.pairing, sending: delegate.sending)
        } label: {
            Image(systemName: "tray.and.arrow.down")
                .accessibilityLabel(AppInfo.name)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let pairing: PairingModel
    let sending: SendModel
    private var notch: NotchController?

    override init() {
        let pairing = PairingModel(store: KeychainStore())
        self.pairing = pairing
        sending = SendModel(pair: { pairing.pair })
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        notch = NotchController(pairing: pairing, sending: sending)
        // The notch must know at once whether a phone is paired, before the panel is ever opened.
        Task { await pairing.load() }
    }
}
