import Core
import Foundation

/// What the Mac does about a request, once it is clear.
extension VoiceModel {
    /// Only for a sentence of its own. The answer to a question needs the model.
    func quickSteps(for words: String) -> [DeviceStep]? {
        guard before.isEmpty else { return nil }
        if let app = AppMemory(defaults: defaults).resolve(words, apps: apps) {
            return [.quick(.openApp(app))]
        }
        return QuickWords.steps(for: words, apps: apps)
    }

    /// Finds the files, which changes nothing. Then it asks, or goes on if nothing is left to ask.
    ///
    /// `otherwise` is for a guess: it is called if there is no file with such a name.
    func prepare(
        _ steps: [DeviceStep], requiresReview: Bool = false, planner: BrainChoice? = nil,
        otherwise: (@MainActor (VoiceModel) -> Void)? = nil
    ) {
        // Only quick words have an `otherwise`, and those come from code. `before` is all that was said.
        let steps = steps.withPlayers
        let needsYes = requiresReview || steps.needsYes(after: otherwise == nil ? before : nil)
        asking = Task {
            var choices: [VoiceReview.Choice] = []
            var isSure = true
            for case .find(let id, let words) in steps {
                let found = await hands.find(words)
                guard !Task.isCancelled else { return }
                guard let first = found.files.first, found.isByName || found.isClose || otherwise == nil else {
                    if let otherwise { otherwise(self) } else { screen = .failed(.noFile(words)) }
                    return
                }
                isSure = isSure && found.isByName && found.files.count == 1
                choices.append(.init(id: id, words: words, files: found.files, chosen: first))
            }
            let review = VoiceReview(steps: steps, choices: choices, needsYes: needsYes, planner: planner)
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

    /// A review row represents an action. File lookups do not have rows of their own.
    public func stopAfter(_ row: Int) {
        guard case .review(let review) = screen, row >= 0 else { return }
        let visible = review.steps.indices.filter {
            if case .find = review.steps[$0] { return false }
            return true
        }
        guard visible.indices.contains(row) else { return }
        let prefix = Array(review.steps[...visible[row]])
        let choices = review.choices.filter { choice in
            prefix.contains(.openFile(choice.id)) || prefix.contains(.fileToPhone(choice.id))
        }
        screen = .review(VoiceReview(steps: prefix, choices: choices, needsYes: true, planner: review.planner))
    }

    /// The person has said yes to what is on screen, and only that happens.
    public func approve() {
        guard case .review(let review) = screen else { return }
        act(review)
    }

    /// Does these one after the other, and stops at the first that fails. What was begun before comes first.
    ///
    /// If this is not `isAll` of the request, the panel stays with the rest.
    func act(_ review: VoiceReview, isAll: Bool = true) {
        if isAll {
            let steps = handled?.steps ?? []
            reset()
            // Not what was there before, or a second tap on yes would do it twice.
            screen = .doing(review.sentences.first ?? "")
            handled = handled.map { ($0.words, steps) }
        }
        handled?.steps += review.steps
        acting = Task { [last = acting] in
            await last?.value
            for step in review.steps {
                guard !Task.isCancelled, await act(step, in: review, isShown: isAll) else { return }
            }
            guard isAll, !Task.isCancelled, isDoing else { return }
            wait(pauses.doing) { $0.closeQuietly() }
        }
    }

    /// Nothing else has come up on screen since.
    private var isDoing: Bool {
        switch screen {
        case .doing, .idle, .review, .planning: true
        default: false
        }
    }

    /// Unless the person is already saying something else.
    private func show(_ text: String, _ isShown: Bool) {
        if case .hearing = screen { return }
        if isShown { screen = .doing(text) }
    }

    private func fail(_ notice: Notice) -> Bool {
        screen = .failed(notice)
        return false
    }

    private func act(_ step: DeviceStep, in review: VoiceReview, isShown: Bool) async -> Bool {
        let id: String
        switch step {
        case .quick(let action): return await act(action, isShown)
        case .find: return true
        case .openFile(let file), .fileToPhone(let file): id = file
        }
        guard let file = review.file(id) else { return fail(.noFile(id)) }
        do {
            if case .openFile = step {
                show("Opening \(file.lastPathComponent)", isShown)
                try hands.open(file: file)
            } else {
                // The notch already shows files on their way.
                screen = .idle
                try hands.sendToPhone(file: file)
            }
            return true
        } catch {
            logger.error("Could not use a file: \(type(of: error))")
            return fail(.didNotOpen(file.lastPathComponent))
        }
    }

    private func act(_ action: QuickAction, _ isShown: Bool) async -> Bool {
        switch action {
        case .openApp(let said):
            guard let app = AppFinder.find(said, in: hands.apps) else {
                return fail(.noApp(said))
            }
            show("Opening \(app)", isShown)
            do { try await hands.open(app: app) } catch {
                logger.error("Could not open an app: \(type(of: error))")
                return fail(.didNotOpen(app))
            }
            if !Task.isCancelled { AppMemory(defaults: defaults).remember(app) }
        case .browser(let link, let browser):
            show("Opening \(browser)", isShown)
            do { try await hands.open(link: link, browser: browser) } catch {
                logger.error("Could not open a browser: \(type(of: error))")
                return fail(.didNotOpen(browser))
            }
        case .openLink(let link):
            let name = link.host()?.replacing(/^www\./, with: "") ?? ""
            show("Opening \(name)", isShown)
            do { try hands.open(link: link) } catch {
                logger.error("Could not open a link: \(type(of: error))")
                return fail(.didNotOpen(name))
            }
        case .textToPhone(let text):
            // The notch already shows how a text goes to the phone, also when it does not arrive.
            screen = .idle
            return await hands.sendToPhone(text)
        case .lockMac:
            show("Locking the Mac", isShown)
            hands.lock()
        case .mac(let wish):
            show(wish.sentence, isShown)
            do { show(try await hands.perform(wish), isShown) } catch is CancellationError {
                if !Task.isCancelled { dismiss() }
                return false
            } catch let trouble as HandsTrouble {
                return fail(trouble.notice)
            } catch {
                logger.error("Could not do something on the Mac: \(type(of: error))")
                return fail(.didNotWork(wish))
            }
        }
        return true
    }
}

extension [DeviceStep] {
    /// The steps that are new. `done` are those that were already done while the person was still talking.
    func after(_ done: [DeviceStep]) -> [DeviceStep] {
        if starts(with: done) { return Array(dropFirst(done.count)) }
        return filter { !done.contains($0) }
    }
}
