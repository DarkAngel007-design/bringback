import AppKit
import AppModel
import SwiftUI

/// What the person says after the name, and the agent's answer, at the notch.
struct VoiceView: View {
    let voice: VoiceModel

    var body: some View {
        switch voice.screen {
        case .idle:
            EmptyView()
        case .hearing(let words):
            row("mic.fill", words.isEmpty ? "I'm listening" : words, isQuiet: words.isEmpty, isMoving: true)
        case .planning(let words):
            VStack(alignment: .leading, spacing: 10) {
                row("mic", words, isQuiet: false, isMoving: false)
                ProgressView().progressViewStyle(.linear)
                HStack {
                    Text("Making a plan").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { voice.dismiss() }.controlSize(.small)
                }
            }
        case .doing(let text):
            row("arrow.up.forward.app", text, isQuiet: false, isMoving: false)
        case .review(let review):
            VoiceReviewView(review: review, voice: voice)
        case .plan(let sentences):
            VStack(alignment: .leading, spacing: 10) {
                Text("This is the plan").font(.callout.weight(.medium))
                PlanSteps(sentences: sentences)
                HStack(alignment: .firstTextBaseline) {
                    Text("Nothing was done. I can't do all of this yet.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("OK") { voice.dismiss() }.controlSize(.small)
                }
            }
        case .question(let question):
            NotchMessage(
                symbol: "questionmark.circle", title: question, detail: "Just say the answer.", button: "Cancel",
                titleLines: 4
            ) { voice.dismiss() }
        case .cannotDo(let reason):
            NotchMessage(symbol: "hand.raised", title: "I can't do that", detail: reason, button: "OK") {
                voice.dismiss()
            }
        case .failed(let notice):
            NotchMessage(
                symbol: "exclamationmark.triangle.fill", title: notice.title, detail: notice.nextStep, button: "OK"
            ) { voice.dismiss() }
        }
    }

    private func row(_ symbol: String, _ text: String, isQuiet: Bool, isMoving: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true)
                .symbolEffect(.pulse, isActive: isMoving)
            // The newest words matter most.
            Text(text).font(.callout.weight(.medium)).lineLimit(4).truncationMode(.head)
                .foregroundStyle(isQuiet ? .secondary : .primary)
            Spacer(minLength: 0)
        }
    }
}

/// What waits for a yes, with the real files, so that nobody sends the wrong one.
private struct VoiceReviewView: View {
    let review: VoiceReview
    let voice: VoiceModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(review.needsYes ? "Shall I do this?" : "Which one do you mean?").font(.callout.weight(.medium))
            if review.sentences.count > 1 || review.choices.isEmpty { PlanSteps(sentences: review.sentences) }
            ForEach(review.choices) { choice in
                VStack(spacing: 2) {
                    ForEach(choice.files, id: \.self) { file in
                        FileRow(file: file, isChosen: file == choice.chosen, isOnly: choice.files.count == 1) {
                            voice.choose(file, for: choice.id)
                        }
                    }
                }
            }
            HStack {
                Button("Cancel") { voice.dismiss() }
                Spacer()
                Button(yes) { voice.approve() }.buttonStyle(.borderedProminent)
            }
        }
    }

    /// Says what happens, if it is only one thing.
    private var yes: String {
        guard review.sentences.count == 1, let step = review.steps.last else { return "Go Ahead" }
        return switch step {
        case .fileToPhone: "Put on Phone"
        case .openFile: "Open"
        default: "Go Ahead"
        }
    }
}

private struct FileRow: View {
    let file: FoundFile
    let isChosen: Bool
    let isOnly: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                    .resizable().frame(width: 26, height: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name).font(.callout).lineLimit(1).truncationMode(.middle)
                    Text("\(place) · \(file.date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if isChosen, !isOnly { Image(systemName: "checkmark").foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.white.opacity(isChosen ? 0.14 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .help(file.url.path)
    }

    private var place: String { file.url.deletingLastPathComponent().lastPathComponent }
}

/// The switch for calling the agent by its name, in the panel.
struct VoiceRow: View {
    let voice: VoiceModel

    var body: some View {
        HStack {
            Image(systemName: "mic").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout)
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle(title, isOn: Binding { voice.isOn } set: { isOn in Task { await voice.turn(on: isOn) } })
                .toggleStyle(.switch).labelsHidden()
                .disabled(!voice.isAvailable)
        }
        .controlSize(.small)
        .help("The microphone stays on while this is on and the Mac is unlocked. No sound is saved or sent.")
    }

    private var title: String { "“\(VoiceModel.call)”" }

    private var text: String {
        if !voice.isAvailable { return "Needs macOS 26 or later" }
        return voice.isOn ? "Say it, then what you want" : "Ask with your voice. Keeps the microphone on"
    }
}

/// Tells when this Mac is locked and unlocked.
@MainActor
final class LockWatch {
    private var observers: [any NSObjectProtocol] = []

    init(onChange: @escaping @MainActor (Bool) -> Void) {
        observers = [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)].map { name, isLocked in
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { _ in MainActor.assumeIsolated { onChange(isLocked) } }
        }
        if LockScreen.isLocked { onChange(true) }
    }
}
