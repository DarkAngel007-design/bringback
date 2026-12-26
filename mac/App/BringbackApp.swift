import AppModel
import Core
import SwiftUI

@main
struct BringbackApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            PanelView(
                pairing: delegate.pairing, sending: delegate.sending, receiving: delegate.receiving,
                network: delegate.network
            )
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
    let receiving: ReceiveModel
    let network = NetworkAccess()
    private var notch: NotchController?

    override init() {
        let pairing = PairingModel(store: KeychainStore())
        self.pairing = pairing
        sending = SendModel(pair: { pairing.pair }, network: network)
        receiving = ReceiveModel(network: network)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let models = NotchModels(pairing: pairing, sending: sending, receiving: receiving, network: network)
        notch = NotchController(models: models)
        followPhone()
        // The notch must know at once whether a phone is paired, before the panel is ever opened.
        Task { await pairing.load() }
    }

    /// Tells sending and receiving whenever a phone was paired, replaced or removed.
    private func followPhone() {
        withObservationTracking {
            _ = pairing.pair?.phone
        } onChange: {
            // This runs just before the change, so look again right after it.
            Task { @MainActor [self] in
                sending.phoneChanged()
                receiving.phoneChanged(pairing.pair, trust: pairing.trust)
                followPhone()
            }
        }
    }
}
