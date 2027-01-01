import AppKit
import AppModel
import Core
import SwiftUI

/// Asks the person something without stopping the rest of the app. Nobody may be at this Mac to answer.
///
/// `NSAlert.runModal` would hold up everything else, also what the phone asks for in the meantime.
@MainActor
final class Question: NSObject, NSWindowDelegate {
    private static var open: Set<Question> = []
    private var window: NSPanel?
    private var answer: ((Bool) -> Void)?

    /// True only for the button called `yes`. Closing the window is a no, and so is a request that was stopped.
    static func ask(_ title: String, _ text: String, yes: String) async -> Bool {
        let question = Question()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                guard !Task.isCancelled else { return done.resume(returning: false) }
                question.show(title, text, yes: yes) { done.resume(returning: $0) }
            }
        } onCancel: {
            Task { @MainActor in question.end(false) }
        }
    }

    /// Something went wrong, and there is only an OK.
    static func tell(_ error: any Error, more: String = "") {
        Question().show(error.localizedDescription, more, yes: nil) { _ in }
    }

    private func show(_ title: String, _ text: String, yes: String?, answer: @escaping (Bool) -> Void) {
        self.answer = answer
        Self.open.insert(self)
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = AppInfo.name
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.delegate = self
        panel.contentView = NSHostingView(
            rootView: QuestionView(title: title, text: text, yes: yes) { [weak self] in self?.end($0) }
        )
        window = panel
        panel.center()
        panel.orderFrontRegardless()
        NSApp.activate()
        panel.makeKey()
    }

    func windowWillClose(_ notification: Notification) { end(false) }

    private func end(_ isYes: Bool) {
        guard let answer else { return }
        self.answer = nil
        window?.delegate = nil
        window?.close()
        Self.open.remove(self)
        answer(isYes)
    }
}

private struct QuestionView: View {
    let title: String
    let text: String
    let yes: String?
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if !text.isEmpty { Text(text).foregroundStyle(.secondary).lineLimit(8).truncationMode(.middle) }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(yes == nil ? "OK" : "Cancel") { answer(false) }.keyboardShortcut(.cancelAction)
                // Not on Return, which the person may be pressing for something else when this comes up.
                if let yes { Button(yes) { answer(true) } }
            }
        }
        .padding(20)
        .frame(width: 340, alignment: .leading)
    }
}
