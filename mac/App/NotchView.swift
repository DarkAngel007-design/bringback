import AppModel
import SwiftUI

/// What grows out of the notch. It is empty unless there is something to show.
struct NotchView: View {
    let pairing: PairingModel
    let sending: SendModel
    let shape: NotchShapeModel
    /// Tells the window how large the panel is, or nil when there is none.
    let onSize: (CGSize?) -> Void

    /// A headline that has been on screen long enough. It stays in the menu bar panel.
    @State private var retired: SendModel.Headline?
    /// Set for a moment after pairing, so the person sees that it worked.
    @State private var justPaired: String?

    private enum Content: Equatable {
        case compare(name: String, code: String, until: Date)
        case paired(String)
        case sending(SendModel.Headline)
    }

    private var content: Content? {
        // The menu bar panel closes when the person clicks anything else, so the digits are here too.
        if case .compare(let name, let code, let until) = pairing.screen {
            return .compare(name: name, code: code, until: until)
        }
        if let justPaired { return .paired(justPaired) }
        guard let headline = sending.headline, headline != retired else { return nil }
        return .sending(headline)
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
        .onChange(of: pairing.screen) { before, now in celebrate(before, now) }
        // Here and not in the menu bar panel, because this view is always there.
        .onChange(of: pairing.pair?.phone) { sending.phoneChanged() }
        .task(id: sending.headline) { await retireWhenOld() }
        .task(id: justPaired) {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { justPaired = nil }
        }
    }

    private func panel(_ content: Content) -> some View {
        Group {
            switch content {
            case .compare(let name, let code, let until):
                VStack(spacing: 14) { CompareView(name: name, code: code, until: until, pairing: pairing) }
            case .paired(let name):
                Label("Paired with \(name)", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
            case .sending(let headline):
                NotchContent(headline: headline, isTargeted: shape.isTargeted, sending: sending)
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

private struct NotchContent: View {
    let headline: SendModel.Headline
    let isTargeted: Bool
    let sending: SendModel

    var body: some View {
        switch headline {
        case .drop(let phone):
            Label("Drop to send to \(phone)", systemImage: "arrow.down.circle.fill")
                .font(.body.weight(.medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(.white.opacity(isTargeted ? 0.25 : 0.1), in: .rect(cornerRadius: 12))
                .animation(.easeOut(duration: 0.15), value: isTargeted)
        case .notPaired:
            NotchMessage(
                symbol: "smartphone", title: "No phone is paired",
                detail: "Click the tray icon in the menu bar to pair one."
            )
        case .explainNetwork:
            NotchMessage(
                symbol: "wifi", title: "Let macOS find your phone",
                detail: "macOS will ask about devices on your network. Allow it, so files can reach your phone.",
                button: "Continue"
            ) { sending.continueToNetwork() }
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
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if more > 0 { Text("+\(more)").foregroundStyle(.secondary) }
                }
                .font(.callout.weight(.medium))
                ProgressView(value: progress).tint(.white)
            }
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

private struct NotchMessage: View {
    let symbol: String
    let title: String
    let detail: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                if let button { Button(button, action: action).controlSize(.small).padding(.top, 2) }
            }
            Spacer(minLength: 0)
        }
    }
}

extension URL {
    static let localNetworkSettings: URL = {
        let privacy = "x-apple.systempreferences:com.apple.preference.security"
        let settings = URL(filePath: "/System/Applications/System Settings.app")
        return URL(string: "\(privacy)?Privacy_LocalNetwork") ?? settings
    }()
}
