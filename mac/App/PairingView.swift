import AppModel
import Core
import SwiftUI

/// Draws whichever pairing screen the model asks for.
struct PairingView: View {
    let pairing: PairingModel
    /// Whether the paired phone is connected right now.
    let isHere: Bool

    var body: some View {
        switch pairing.screen {
        case .loading:
            ProgressView().controlSize(.small).padding(.vertical, 24)
        case .notPaired:
            Message(
                symbol: "smartphone",
                title: "Pair your Android phone",
                detail: "Your phone and this Mac need to be on the same Wi-Fi."
            )
            Actions(main: "Show QR Code") { await pairing.startPairing() }
        case .paired(let phone):
            PairedPhoneView(phone: phone, isHere: isHere, pairing: pairing)
        case .confirmReplace(let phone):
            Message(
                symbol: "smartphone",
                title: "Replace “\(phone.name)”?",
                detail: "This Mac works with one phone. The current one stays paired until you confirm the new one."
            )
            Actions(main: "Continue", other: "Cancel") { await pairing.showCode() } otherAction: {
                await pairing.cancel()
            }
        case .confirmUnpair(let phone):
            Message(
                symbol: "smartphone",
                title: "Unpair “\(phone.name)”?",
                detail: "It won't be able to connect to this Mac until you pair it again."
            )
            Actions(main: "Unpair", role: .destructive, other: "Cancel") { pairing.unpair() } otherAction: {
                await pairing.cancel()
            }
        case .scan(let content, let until):
            ScanView(content: content, until: until, pairing: pairing)
        case .compare(let name, let code, let until):
            CompareView(name: name, code: code, until: until, pairing: pairing)
        case .notice(let notice):
            Message(symbol: "exclamationmark.triangle.fill", title: notice.title, detail: notice.nextStep)
            Actions(main: "OK") { await pairing.dismiss() }
        }
    }
}

private struct PairedPhoneView: View {
    let phone: PairedPhone
    let isHere: Bool
    let pairing: PairingModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "smartphone").font(.title).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(phone.name).font(.body.weight(.medium)).lineLimit(2)
                Text(isHere ? "Connected" : "Not in reach. Files wait until it is back.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Circle().fill(isHere ? .green : .gray.opacity(0.5)).frame(width: 10, height: 10).accessibilityHidden(true)
        }
        .padding(12)
        .animation(.default, value: isHere)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        HStack {
            Button("Unpair…") { pairing.askToUnpair() }
            Spacer()
            Button("Pair Another Phone…") { Task { await pairing.startPairing() } }
        }
    }
}

private struct ScanView: View {
    let content: Data
    let until: Date
    let pairing: PairingModel

    var body: some View {
        if let image = QRCode.image(for: content) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 208, height: 208)
                // White in dark mode too, because many scanners need it.
                .background(.white)
                .clipShape(.rect(cornerRadius: 12))
                .accessibilityElement()
                .accessibilityLabel("QR code for pairing")
        }
        VStack(spacing: 4) {
            Text("Scan this with \(AppInfo.name) on your phone").font(.body.weight(.medium))
            TimeLeft(until: until)
        }
        .multilineTextAlignment(.center)
        Actions(other: "Cancel") { await pairing.cancel() }
        #if DEBUG
        // For scripts/fake_phone.py, which has no camera. Release builds never copy the secret.
        Button("Copy for the Fake Phone") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(content, forType: .string)
        }
        .buttonStyle(.link)
        .font(.caption)
        #endif
    }
}

/// The six digits, in the menu bar panel and at the notch.
struct CompareView: View {
    let name: String
    let code: String
    let until: Date
    let pairing: PairingModel

    var body: some View {
        VStack(spacing: 4) {
            Text("Does “\(name)” show this code?").font(.body.weight(.medium)).lineLimit(3)
            TimeLeft(until: until)
        }
        .multilineTextAlignment(.center)
        Text("\(code.prefix(3)) \(code.suffix(3))")
            .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            // Read as single digits, not as a number in the hundred thousands.
            .accessibilityLabel(code.map(String.init).joined(separator: " "))
        Text("If your phone shows other digits or an error, cancel.")
            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        fromAnywhere
        // Neither button answers to Return, so nobody confirms by accident.
        HStack {
            Button("Cancel") { Task { await pairing.cancel() } }
            Spacer()
            Button("They Match") { Task { await pairing.confirm() } }.buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
    }

    private var fromAnywhere: some View {
        Toggle(isOn: Binding { pairing.isAllowedFromAnywhere } set: { pairing.isAllowedFromAnywhere = $0 }) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Also reach this Mac when you're out").font(.callout)
                Text("Goes over the internet, always encrypted. The Mac has to be awake.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TimeLeft: View {
    let until: Date

    var body: some View {
        // The range must not run backwards, which it would for a moment as time runs out.
        Text("\(Text(timerInterval: Date.now...max(until, .now), countsDown: true)) left")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }
}

private struct Message: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.body.weight(.medium))
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 8)
    }
}

/// The buttons at the bottom of a screen.
private struct Actions: View {
    var main: String?
    var role: ButtonRole?
    var other: String?
    var mainAction: () async -> Void = {}
    var otherAction: () async -> Void = {}

    init(
        main: String, role: ButtonRole? = nil, other: String? = nil,
        mainAction: @escaping () async -> Void, otherAction: @escaping () async -> Void = {}
    ) {
        (self.main, self.role, self.other) = (main, role, other)
        (self.mainAction, self.otherAction) = (mainAction, otherAction)
    }

    init(other: String, otherAction: @escaping () async -> Void) {
        (self.other, self.otherAction) = (other, otherAction)
    }

    var body: some View {
        HStack {
            if let other {
                Button(other) { Task { await otherAction() } }.keyboardShortcut(.cancelAction)
            }
            if let main {
                if other != nil { Spacer() }
                Button(main, role: role) { Task { await mainAction() } }
                    .buttonStyle(.borderedProminent)
                    .tint(role == .destructive ? .red : nil)
            }
        }
        .controlSize(.large)
    }
}
