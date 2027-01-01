import AppKit
import AppModel
import SwiftUI

/// Where to drop a file: on the left for the phone, on the right for the agent.
struct DropTargets: View {
    let phone: String?
    let isBusy: Bool
    let target: DropTarget?

    var body: some View {
        HStack(spacing: 8) {
            half(
                phone.map { "Send to \($0)" } ?? "No phone paired", symbol: "smartphone",
                isOn: phone != nil, isTargeted: target == .phone
            )
            half(
                isBusy ? "Agent is busy" : "Ask the agent", symbol: "sparkles",
                isOn: !isBusy, isTargeted: target == .agent
            )
        }
        .animation(.easeOut(duration: 0.15), value: target)
    }

    private func half(_ title: String, symbol: String, isOn: Bool, isTargeted: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3).accessibilityHidden(true)
            Text(title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(.white.opacity(isTargeted && isOn ? 0.28 : 0.1), in: .rect(cornerRadius: 12))
        .opacity(isOn ? 1 : 0.45)
    }
}

/// One job for the agent, at the notch.
struct JobView: View {
    let jobs: JobModel

    var body: some View {
        switch jobs.screen {
        case .idle:
            EmptyView()
        case .ask(let files):
            AskView(files: files, jobs: jobs)
        case .planning(let wish):
            JobProgress(title: "Making a plan", detail: "“\(wish)”", value: nil, jobs: jobs)
        case .review(let sentences, let unused):
            ReviewView(sentences: sentences, unused: unused, jobs: jobs)
        case .running(let sentence, let step, let count):
            JobProgress(
                title: sentence, detail: "Step \(step) of \(count)",
                value: Double(step - 1) / Double(count), jobs: jobs
            )
        case .done(let files, let remarks):
            NotchMessage(
                symbol: "checkmark.circle.fill",
                title: files.count == 1 ? files[0].lastPathComponent : "\(files.count) files",
                detail: (["Done."] + remarks).joined(separator: " "), button: "Show in Finder",
                action: {
                    NSWorkspace.shared.activateFileViewerSelecting(files)
                    jobs.cancel()
                },
                close: { jobs.cancel() }
            )
        case .cannotDo(let reason):
            NotchMessage(
                symbol: "hand.raised", title: "I can't do that", detail: reason, button: "OK",
                action: { jobs.cancel() }, change: { jobs.change() }
            )
        case .failed(let notice):
            NotchMessage(
                symbol: "exclamationmark.triangle.fill", title: notice.title, detail: notice.nextStep, button: "OK",
                action: { jobs.cancel() }, change: { jobs.change() }
            )
        }
    }
}

private struct AskView: View {
    let files: [URL]
    let jobs: JobModel

    @State private var wish = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(files.count == 1 ? files[0].lastPathComponent : "\(files.count) files")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            WishField(wish: $wish) { jobs.submit(wish) }
            HStack {
                Button("Cancel") { jobs.cancel() }
                Spacer()
                Button("Copy Page") { jobs.submit("copy the page as it is") }
                Button("Make Notes") { jobs.submit("make notes") }
                Button("Ask") { jobs.submit(wish) }
                    .buttonStyle(.borderedProminent)
                    .disabled(wish.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .controlSize(.small)
        }
        .onExitCommand { jobs.cancel() }
        .onAppear { wish = jobs.wish }
    }
}

/// Where the person types what they want. It has the keyboard as soon as it is there.
struct WishField: View {
    @Binding var wish: String
    let submit: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("What should I do?", text: $wish, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.body)
            .lineLimit(1...4)
            .focused($isFocused)
            // In a field with several lines, Return would otherwise begin a new one.
            .onKeyPress(.return) {
                submit()
                return .handled
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.white.opacity(0.14), in: .rect(cornerRadius: 9))
            .task {
                // The window needs a moment to take the keyboard.
                try? await Task.sleep(for: .milliseconds(80))
                isFocused = true
                try? await Task.sleep(for: .milliseconds(30))
                // All of it would be selected, and the first letter would delete what is only to be corrected.
                let fields = NSApp.windows.compactMap { $0.firstResponder as? NSTextView }
                for field in fields where field.string == wish && !wish.isEmpty {
                    field.setSelectedRange(NSRange(location: wish.utf16.count, length: 0))
                }
            }
    }
}

/// The plan, in words that code wrote from the steps. Nothing runs before Go Ahead.
private struct ReviewView: View {
    let sentences: [String]
    let unused: [String]
    let jobs: JobModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This is the plan").font(.callout.weight(.medium))
            PlanSteps(sentences: sentences)
            VStack(alignment: .leading, spacing: 3) {
                if !unused.isEmpty { Text("Not used: \(unused.joined(separator: ", "))").lineLimit(2) }
                Text(BrainConfig.provider == "local" ? "Runs on this Mac."
                    : "AI steps send their input to \(BrainConfig.model(BrainConfig.provider)).")
            }
            .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { jobs.cancel() }
                Spacer()
                Button("Change") { jobs.change() }
                Button("Go Ahead") { jobs.approve() }.buttonStyle(.borderedProminent)
            }
        }
    }
}

/// The steps of a plan, with numbers.
struct PlanSteps: View {
    let sentences: [String]

    var stopAfter: ((Int) -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(sentences.enumerated()), id: \.offset) { number, sentence in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(number + 1).").foregroundStyle(.secondary).monospacedDigit()
                        Text(sentence).fixedSize(horizontal: false, vertical: true)
                        if let stopAfter, number < sentences.count - 1 {
                            Spacer()
                            Button("Stop here") { stopAfter(number) }.controlSize(.small)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: min(220, CGFloat(sentences.count * 42)))
        .font(.callout)
    }
}

private struct JobProgress: View {
    let title: String
    let detail: String
    let value: Double?
    let jobs: JobModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cancel") { jobs.cancel() }.controlSize(.small)
            }
            if let value { ProgressView(value: value).tint(.white) } else { ProgressView().progressViewStyle(.linear) }
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }
}
