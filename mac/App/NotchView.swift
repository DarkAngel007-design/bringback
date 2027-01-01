import AppModel
import SwiftUI

/// Everything the notch can show something about.
struct NotchModels {
    let pairing: PairingModel
    let sending: SendModel
    let receiving: ReceiveModel
    let network: NetworkAccess
    let jobs: JobModel
    let clip: ClipModel
    let remote: RemoteModel
    let control: RemoteModel
    let voice: VoiceModel
}

/// What grows out of the notch. It is empty unless there is something to show.
struct NotchView: View {
    let models: NotchModels
    let shape: NotchShapeModel
    /// Tells the window how large the panel is, or nil when there is none.
    let onSize: (CGSize?) -> Void
    /// Tells the window whether the person is about to type.
    let onTyping: (Bool) -> Void

    /// A headline that has been on screen long enough. It stays in the menu bar panel.
    @State private var retired: SendModel.Headline?
    /// Set for a moment after pairing, so the person sees that it worked.
    @State private var justPaired: String?
    /// Set for a moment when the phone opens the remote, so that nobody uses it unseen.
    @State private var showsRemote = false

    private enum Content: Equatable {
        case compare(name: String, code: String, until: Date)
        case paired(String)
        case left(String)
        case askRemote(String)
        case askControl(String)
        case remoteOpen
        case sending(SendModel.Headline)
        case receiving(ReceiveModel.Headline)
        case drop
        case job
        case voice
        case clip(ClipModel.Headline)
    }

    private var pairing: PairingModel { models.pairing }
    private var sending: SendModel { models.sending }

    private var content: Content? {
        // The menu bar panel closes when the person clicks anything else, so the digits are here too.
        if case .compare(let name, let code, let until) = pairing.screen {
            return .compare(name: name, code: code, until: until)
        }
        if let justPaired { return .paired(justPaired) }
        if let left = pairing.lastLeft { return .left(left) }
        if let phone = models.remote.asking { return .askRemote(phone) }
        if let phone = models.control.asking { return .askControl(phone) }
        if shape.swallows > 0 { return nil }
        if sending.isDragging { return .drop }
        // The person is speaking right now. A job that waits comes back afterwards.
        if models.voice.screen != .idle { return .voice }
        if models.jobs.screen != .idle { return .job }
        if showsRemote { return .remoteOpen }
        if let clip = models.clip.headline { return .clip(clip) }
        let outgoing = sending.headline == retired ? nil : sending.headline
        if let outgoing, outgoing.needsPerson { return .sending(outgoing) }
        if let incoming = models.receiving.headline { return .receiving(incoming) }
        return outgoing.map(Content.sending)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let content {
                panel(content)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .animation(.snappy(duration: 0.25), value: content == nil)
        .onChange(of: content == nil) { if content == nil { onSize(nil) } }
        .onChange(of: isTyping) { onTyping(isTyping) }
        .onChange(of: pairing.screen) { before, now in celebrate(before, now) }
        .task(id: sending.headline) { await retireWhenOld() }
        .task(id: models.remote.isOpen) {
            showsRemote = models.remote.isOpen
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { showsRemote = false }
        }
        .task(id: pairing.lastLeft) { await forgetWhoLeft() }
        .task(id: justPaired) {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { justPaired = nil }
        }
    }

    private func forgetWhoLeft() async {
        guard pairing.lastLeft != nil else { return }
        try? await Task.sleep(for: .seconds(4))
        if !Task.isCancelled { pairing.lastLeft = nil }
    }

    private var isTyping: Bool {
        if case .editing = models.voice.screen { return content == .voice }
        if case .ask = models.jobs.screen { return content == .job }
        return false
    }

    private func panel(_ content: Content) -> some View {
        Group {
            switch content {
            case .compare(let name, let code, let until):
                VStack(spacing: 14) { CompareView(name: name, code: code, until: until, pairing: pairing) }
            case .paired(let name):
                Label("Paired with \(name)", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
            case .left(let name):
                Label("\(name) has unpaired", systemImage: "link.badge.minus")
                    .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
            case .askRemote(let phone):
                AskRemote(phone: phone, remote: models.remote)
            case .askControl(let phone):
                AskRemote(phone: phone, remote: models.control)
            case .remoteOpen:
                Label("Remote opened on your phone", systemImage: "av.remote")
                    .font(.callout.weight(.medium)).lineLimit(1)
            case .sending(let headline):
                NotchContent(headline: headline, sending: sending, network: models.network)
            case .receiving(let headline):
                NotchReceiving(
                    headline: headline, phone: pairing.pair?.phone.name, receiving: models.receiving, jobs: models.jobs
                )
            case .drop:
                DropTargets(phone: pairing.pair?.phone.name, isBusy: models.jobs.isBusy, target: shape.target)
            case .job:
                JobView(jobs: models.jobs)
            case .voice:
                VoiceView(voice: models.voice)
            case .clip(let headline):
                NotchClip(headline: headline) { models.clip.dismiss() }
            }
        }
        .padding(.top, max(shape.notch.height, 8) + 4)
        .padding([.horizontal, .bottom], 16)
        .frame(width: max(shape.notch.width + 80, 320))
        .fixedSize(horizontal: false, vertical: true)
        .background(.black, in: .rect(bottomLeadingRadius: 22, bottomTrailingRadius: 22))
        .onGeometryChange(for: CGSize.self, of: \.size) { onSize($0) }
    }

    private func celebrate(_ before: PairingModel.Screen, _ now: PairingModel.Screen) {
        if case .compare = before, case .paired(let phone) = now { justPaired = phone.name }
    }

    /// "Waiting" can last for hours, so it leaves the notch after a few seconds.
    private func retireWhenOld() async {
        retired = nil
        guard let headline = sending.headline, case .waiting = headline else { return }
        try? await Task.sleep(for: .seconds(4))
        if !Task.isCancelled { retired = headline }
    }
}

/// Only the person at this Mac can let a phone control it.
private struct AskRemote: View {
    let phone: String
    let remote: RemoteModel

    private var title: String {
        switch remote.purpose {
        case .remote: "Let “\(phone)” control this Mac?"
        case .control: "Let “\(phone)” see your screen, move the pointer and type?"
        }
    }

    private var detail: String {
        switch remote.purpose {
        case .remote:
            "It can lock the screen, keep the Mac awake, play music and set the volume, each time after a "
                + "fingerprint or PIN on the phone."
        case .control:
            "Each time after a fingerprint on the phone, and never with its PIN. macOS asks you about "
                + "Accessibility and Screen Recording next."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "av.remote").font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.callout.weight(.medium))
                    Text(detail)
                        .font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Don't Allow") { remote.answer(false) }
                Button("Allow") { remote.answer(true) }.buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        }
    }
}

/// Text and links between the two clipboards.
private struct NotchClip: View {
    let headline: ClipModel.Headline
    let close: () -> Void

    var body: some View {
        switch headline {
        case .copied(let line): row("doc.on.clipboard.fill", "Copied from your phone", line)
        case .code: row("key.fill", "Code copied", "It's cleared in 60 seconds")
        case .opened(let host): row("safari.fill", "Opened from your phone", host)
        case .sending: row("arrow.up", "Sending your clipboard", nil)
        case .sent: row("checkmark.circle.fill", "On your phone's clipboard", nil)
        case .failed(let notice):
            NotchMessage(
                symbol: "exclamationmark.triangle.fill", title: notice.title, detail: notice.nextStep, button: "OK",
                action: close
            )
        }
    }

    private func row(_ symbol: String, _ title: String, _ detail: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title3).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium)).lineLimit(1)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct NotchContent: View {
    let headline: SendModel.Headline
    let sending: SendModel
    let network: NetworkAccess

    var body: some View {
        switch headline {
        case .drop:
            // Shown as two halves, by `DropTargets`.
            EmptyView()
        case .notPaired:
            NotchMessage(
                symbol: "smartphone", title: "No phone is paired",
                detail: "Click the boomerang in the menu bar to pair one."
            )
        case .explainNetwork:
            NotchMessage(
                symbol: "wifi", title: "Let macOS find your phone",
                detail: "macOS will ask about devices on your network. Allow it, so files can reach your phone.",
                button: "Continue"
            ) { network.proceed() }
        case .networkBlocked:
            NotchMessage(
                symbol: "wifi.exclamationmark", title: "macOS is blocking the local network",
                detail: "Turn it on in System Settings, under Privacy & Security, Local Network.",
                button: "Open Settings"
            ) { NSWorkspace.shared.open(.localNetworkSettings) }
        case .failed(let name, let notice):
            NotchMessage(
                symbol: "exclamationmark.triangle.fill", title: name, detail: "\(notice.title). \(notice.nextStep)",
                button: "OK"
            ) { sending.clearFailed() }
        case .sending(let name, let progress, let more):
            NotchProgress(symbol: "arrow.up", name: name, progress: progress, more: more) { sending.removeCurrent() }
        case .waiting(let phone, let count):
            NotchMessage(
                symbol: "clock", title: "Waiting for \(phone)",
                detail: (count == 1 ? "Your file goes" : "\(count) files go") + " as soon as it's on the same Wi-Fi."
            )
        case .sent(let name):
            Label("Sent \(name)", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
        }
    }
}

private struct NotchReceiving: View {
    let headline: ReceiveModel.Headline
    let phone: String?
    let receiving: ReceiveModel
    let jobs: JobModel

    var body: some View {
        switch headline {
        case .receiving(let name, let progress, let more):
            NotchProgress(symbol: "arrow.down", name: name, progress: progress, more: more)
        case .received(let files):
            ArrivedView(files: files, phone: phone, isAgentBusy: jobs.isBusy) {
                receiving.dismiss()
                jobs.drop(files)
            } close: {
                receiving.dismiss()
            }
            .onHover { receiving.hold($0) }
        case .problem(let notice):
            NotchMessage(
                symbol: "exclamationmark.triangle.fill", title: notice.title, detail: notice.nextStep, button: "OK"
            ) { receiving.dismiss() }
        }
    }
}

private struct NotchProgress: View {
    let symbol: String
    let name: String
    let progress: Double?
    let more: Int
    var cancel: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer()
                if more > 0 { Text("+\(more)").foregroundStyle(.secondary) }
                if let cancel {
                    Button("Cancel \(name)", systemImage: "xmark.circle.fill", action: cancel)
                        .labelStyle(.iconOnly).buttonStyle(.plain).font(.title3).foregroundStyle(.secondary)
                        .help("Cancel")
                }
            }
            .font(.callout.weight(.medium))
            ProgressView(value: progress).tint(.white)
        }
    }
}

struct NotchMessage: View {
    let symbol: String
    let title: String
    let detail: String
    var button: String?
    var titleLines = 1
    /// What `button` does. It has to come before `close`, or Swift gives a closure without a name to that one.
    var action: () -> Void = {}
    /// For a message that can also be closed without doing anything.
    var close: (() -> Void)?
    /// For a request that can be said in other words.
    var change: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout.weight(.medium)).lineLimit(titleLines).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                if let button {
                    HStack {
                        Button(button, action: action)
                        if let close { Button("Close", action: close) }
                        if let change { Button("Change", action: change) }
                    }
                    .controlSize(.small).padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

extension URL {
    static let localNetworkSettings = privacySettings("LocalNetwork")
    static let screenRecordingSettings = privacySettings("ScreenCapture")
    static let accessibilitySettings = privacySettings("Accessibility")
    static let cameraSettings = privacySettings("Camera")
    static let microphoneSettings = privacySettings("Microphone")

    private static func privacySettings(_ page: String) -> URL {
        let privacy = "x-apple.systempreferences:com.apple.preference.security"
        let settings = URL(filePath: "/System/Applications/System Settings.app")
        return URL(string: "\(privacy)?Privacy_\(page)") ?? settings
    }
}
