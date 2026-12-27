import Core
import Foundation

/// What the Mac does about a request, once it is clear.
extension VoiceModel {
    /// Only for a sentence of its own. The answer to a question needs the model.
    func quickSteps(for words: String) -> [DeviceStep]? {
        before.isEmpty ? QuickWords.steps(for: words, apps: apps) : nil
    }

    /// Finds the files, which changes nothing. Then it asks, or goes on if nothing is left to ask.
    ///
    /// `otherwise` is for a guess: it is called if there is no file with such a name.
    func prepare(_ steps: [DeviceStep], otherwise: (@MainActor (VoiceModel) -> Void)? = nil) {
        // Only quick words have an `otherwise`, and those come from code. `before` is all that was said.
        let needsYes = steps.needsYes(after: otherwise == nil ? before : nil)
        asking = Task {
            var choices: [VoiceReview.Choice] = []
            var isSure = true
            for case .find(let id, let words) in steps {
                let found = await hands.find(words)
                guard !Task.isCancelled else { return }
                guard let first = found.files.first, found.isByName || otherwise == nil else {
                    if let otherwise { otherwise(self) } else { screen = .failed(.noFile(words)) }
                    return
                }
                isSure = isSure && found.isByName && found.files.count == 1
                choices.append(.init(id: id, words: words, files: found.files, chosen: first))
            }
            let review = VoiceReview(steps: steps, choices: choices, needsYes: needsYes)
            if isSure, !needsYes { act(review) } else { screen = .review(review) }
        }
    }

    /// The person means this file.
    public func choose(_ file: FoundFile, for id: String) {
        guard case .review(var review) = screen, let index = review.choices.firstIndex(where: { $0.id == id }),
              review.choices[index].files.contains(file)
        else { return }
        review.choices[index].chosen = file
        screen = .review(review)
    }

    /// The person has said yes to what is on screen, and only that happens.
    public func approve() {
        guard case .review(let review) = screen else { return }
        act(review)
    }

    /// Does these one after the other, and stops at the first that fails.
    private func act(_ review: VoiceReview) {
        // The panel stays open in between, or it would flicker.
        let shown = screen
        reset()
        (screen, skipsPiece) = (shown, isInPiece)
        asking = Task {
            for step in review.steps {
                guard !Task.isCancelled, await act(step, in: review) else { return }
            }
            wait(pauses.doing) { $0.reset() }
        }
    }

    private func act(_ step: DeviceStep, in review: VoiceReview) async -> Bool {
        let id: String
        switch step {
        case .quick(let action): return await act(action)
        case .find: return true
        case .openFile(let file), .fileToPhone(let file): id = file
        }
        guard let file = review.file(id) else { return false }
        do {
            if case .openFile = step {
                screen = .doing("Opening \(file.lastPathComponent)")
                try hands.open(file: file)
            } else {
                // The notch already shows files on their way.
                screen = .idle
                try hands.sendToPhone(file: file)
            }
            return true
        } catch {
            logger.error("Could not use a file: \(type(of: error))")
            screen = .failed(.didNotOpen(file.lastPathComponent))
            return false
        }
    }

    private func act(_ action: QuickAction) async -> Bool {
        switch action {
        case .openApp(let said):
            guard let app = AppFinder.find(said, in: hands.apps) else {
                screen = .failed(.noApp(said))
                return false
            }
            screen = .doing("Opening \(app)")
            do { try await hands.open(app: app) } catch {
                logger.error("Could not open an app: \(type(of: error))")
                screen = .failed(.didNotOpen(app))
                return false
            }
        case .openLink(let link):
            let name = link.host()?.replacing(/^www\./, with: "") ?? ""
            screen = .doing("Opening \(name)")
            do { try hands.open(link: link) } catch {
                logger.error("Could not open a link: \(type(of: error))")
                screen = .failed(.didNotOpen(name))
                return false
            }
        case .textToPhone(let text):
            // The notch already shows how a text goes to the phone, also when it does not arrive.
            screen = .idle
            return await hands.sendToPhone(text)
        case .lockMac:
            screen = .doing("Locking the Mac")
            hands.lock()
        }
        return true
    }
}
