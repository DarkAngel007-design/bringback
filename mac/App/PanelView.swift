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
    let clip: ClipModel
    let remote: RemoteModel
    let anywhere: AnywhereModel
    let screen: ScreenModel
    let display: DisplayModel
    let control: ControlModel
    let savedPhones: SavedPhones
    let guarding: GuardModel
    let voice: VoiceModel
    let sound: SoundModel
    let share: NotchShare
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 16) {
            header
            PairingView(
                pairing: pairing, isHere: presence.isHere, battery: presence.battery, waiting: savedPhones.waiting
            )
            if pairing.pair != nil {
                VStack(spacing: 8) {
                    sendClipboard
                    showScreen
                    useAsDisplay
                }
            }
            if remote.isAllowed { remoteRow }
            if control.remote.isAllowed { controlRow }
            if control.remote.isAllowed, !sound.hasMicrophone { MicrophoneRow(sound: sound) }
            if pairing.pair != nil {
                anywhereRow
                GuardRow(guarding: guarding)
            }
            VoiceRow(voice: voice)
            SettingsLink { Text("AI model settings") }
            if pairing.pair != nil { FolderRow(receiving: receiving) }
            NotchShareRow(share: share)
            if let problem { permission(problem) }
            SendingView(sending: sending)
            ReceivedView(files: receiving.recent)
            if network.isBlocked { blocked }
        }
        .padding(16)
        .frame(width: 300)
        // Tries again if the Keychain could not be read when the app opened.
        .onAppear { control.refreshPermissions() }
        .task { await pairing.load() }
        .task {
            // While the panel is open, so that it also notices when the other app has quit.
            while !Task.isCancelled {
                let found = NotchController.homeScreen.flatMap(NotchNeighbour.find)
                if found != share.neighbour { share.neighbour = found }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var problem: Notice? { display.problem ?? control.problem ?? guarding.problem ?? voice.problem }

    private var remoteRow: some View {
        HStack {
            Image(systemName: "av.remote")
                .foregroundStyle(remote.isOpen ? .green : .secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Remote").font(.callout)
                Text(remote.isOpen ? "Open on your phone" : remote.isKeptAwake ? "Keeps this Mac awake" : "Locked")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if remote.isKeptAwake { Button("Let Sleep") { remote.stayAwake(false) } }
            Button("Turn Off") { remote.turnOff() }
        }
        .controlSize(.small)
    }

    private var controlText: String {
        guard control.remote.isOpen else { return "Locked" }
        return sound.hearsPhone ? "In use, and your phone is the microphone" : "In use on your phone"
    }

    private var controlRow: some View {
        HStack {
            Image(systemName: "cursorarrow.motionlines")
                .foregroundStyle(control.remote.isOpen ? .green : .secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Screen and Pointer").font(.callout)
                Text(controlText)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Turn Off") { control.remote.turnOff() }
        }
        .controlSize(.small)
    }

    private var anywhereRow: some View {
        HStack {
            Image(systemName: "globe").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("From anywhere").font(.callout)
                Text(anywhereText).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("From anywhere", isOn: Binding { anywhere.isOn } set: { anywhere.turn(on: $0) })
                .toggleStyle(.switch).labelsHidden()
        }
        .controlSize(.small)
        .help("Your phone can reach this Mac outside of your Wi-Fi. Only that phone, and everything stays encrypted.")
    }

    private var anywhereText: String {
        switch anywhere.state {
        case .off: "Only on the same Wi-Fi"
        case .waitingForPhone: "Open \(AppInfo.name) on your phone once at home"
        case .ready: "Your phone can also reach this Mac on the go"
        case .failed: "No way out right now. Is this Mac online?"
        }
    }

    private var sendClipboard: some View {
        Button {
            Task { await clip.send() }
        } label: {
            HStack {
                Label("Send Clipboard", systemImage: "doc.on.clipboard")
                Spacer()
                Text(SendShortcut.name).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .disabled(!presence.isHere)
        .help("Puts what you copied on your phone's clipboard. \(SendShortcut.name) does the same in every app.")
    }

    private var showScreen: some View {
        Button {
            if screen.state == .off { screen.ask() } else { screen.close() }
        } label: {
            HStack {
                switch screen.state {
                case .off: Label("Show Phone Screen", systemImage: "rectangle.portrait.on.rectangle.portrait")
                case .asking: Label("Say Yes on Your Phone…", systemImage: "hourglass")
                case .showing: Label("Stop Showing Phone Screen", systemImage: "stop.circle")
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .disabled(!presence.isHere && screen.state == .off)
        .help("Shows your phone's screen, for your mouse and keyboard as well. Your phone asks each time.")
    }

    private var useAsDisplay: some View {
        Button {
            if display.state == .off { display.ask() } else { display.close() }
        } label: {
            HStack {
                switch display.state {
                case .off: Label("Use Phone as Display", systemImage: "display")
                case .asking: Label("Open It on Your Phone…", systemImage: "hourglass")
                case .showing: Label("Stop Using Phone as Display", systemImage: "stop.circle")
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .disabled(!presence.isHere && display.state == .off)
        .help("Adds your phone as one more display. Arrange it in System Settings, under Displays.")
    }

    private func permission(_ problem: Notice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text(problem.title).font(.callout.weight(.medium))
            Text(problem.nextStep)
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Open Settings") {
                let page: URL = switch problem {
                case .mayNotPoint: .accessibilitySettings
                case .mayNotPhotograph: .cameraSettings
                case .mayNotListen, .cannotListen: .microphoneSettings
                default: .screenRecordingSettings
                }
                NSWorkspace.shared.open(page)
            }
            .controlSize(.small)
        }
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
            Button("Open") {
                openWindow(id: "main")
                NSApp.activate()
            }
            .controlSize(.small)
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
