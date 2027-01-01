import Core
import Foundation

/// What belongs to a request, and when the person has finished it.
extension VoiceModel {
    func hear(_ heard: Heard) {
        defer { isInPiece = !heard.isFinal }
        if let part = heard.part {
            guard part != closed else { return }
            self.part = part
        }
        guard !skipsPiece else {
            skipsPiece = !heard.isFinal
            return
        }
        guard take(heard) else { return }
        let words = PassedOn.text(in: request.all) == nil ? WakeName.afterTakingBack(request.all) : request.all
        // Nothing new. What is on screen goes on.
        if let handled, RequestWords.isSame(handled.words, words) { return }
        if let handled {
            let more = RequestWords.tail(of: words, after: handled.words) ?? words
            // "Open Spotify", and a moment later: "never mind".
            if WakeName.isGoodbye(more) { return heard.isFinal ? putAway() : () }
            guard goesOn(more) else {
                if heard.isFinal {
                    // The person talks to somebody else now.
                    endRequest()
                } else if case .doing = screen, more.split(separator: " ").count <= 3 {
                    // It could still become "never mind", so the time does not run out in the middle of that.
                    wait(pauses.doing) { $0.closeQuietly() }
                }
                return
            }
        }
        screen = .hearing(words)
        getReady(for: words, isFinal: heard.isFinal)
        wait(pause(after: words, isFinal: heard.isFinal)) { $0.finish(words) }
    }

    /// Whether words after a request belong to it. Otherwise it would go on listening to everything that is said.
    private func goesOn(_ more: String) -> Bool {
        switch screen {
        case .hearing: true
        // The model has only begun, and somebody adds "on Tuesday".
        case .planning: ContinuousClock.now - handledAt < pauses.adding
        default: QuickWords.isMore(more) || QuickWords.steps(for: more, apps: apps) != nil
        }
    }

    /// Adds the words to the request. Returns false if they are not for it.
    private func take(_ heard: Heard) -> Bool {
        if let words = WakeName.words(in: heard.text, isFinal: heard.isFinal) {
            // Whoever says the name again starts again.
            if !request.hasName || !request.continues(heard) {
                reset()
                (handled, isOver) = (nil, false)
                apps = hands.apps
                logger.info("Heard the name")
                // Loading it takes longer than speaking.
                Task { [agent] in try? await agent.warm() }
            }
            request.call(words, heard)
            // All of it is in these words.
            before = ""
            return true
        }
        if request.hasName, request.continues(heard), WakeName.isAnother(heard.text) {
            // "Hey, bring back", and then "the old one". Nobody has called.
            reset()
            return false
        }
        if case .question(let question) = screen {
            clarification = question
            handled = nil
            request.clear()
            request.add(heard.text, heard)
        } else if case .hearing = screen {
            // The name can disappear when macOS changes its mind about a word. The words so far stay.
            let words = request.all.isEmpty ? QuickWords.more(heard.text) ?? heard.text : heard.text
            request.add(words, heard)
        } else if case .doing = screen, !isOver, let more = QuickWords.more(heard.text),
                  QuickWords.isMore("and \(more)") {
            // "Open Spotify", and after a breath: "and lock the Mac".
            handled = nil
            request.clear()
            request.add(more, heard)
        } else {
            // "Never mind" also counts while something is on screen.
            // But not while the person types, because then they talk to somebody else.
            if case .editing = screen { return false }
            if heard.isFinal, screen != .idle, WakeName.isGoodbye(heard.text) { putAway() }
            return false
        }
        return true
    }

    private func pause(after words: String, isFinal: Bool) -> Duration {
        if words.isEmpty { return pauses.first }
        if isFinal, WakeName.isGoodbye(words) { return pauses.clear }
        guard let steps = quickSteps(for: words) else {
            if !isFinal { return pauses.stuck }
            return QuickWords.isUnfinished(words) ? max(pauses.unfinished, pauses.more) : pauses.more
        }
        // A pause after the address can precede a browser choice. Opening now would launch twice.
        if steps.contains(where: { if case .quick(.openLink) = $0 { true } else { false } }) {
            return isFinal ? max(pauses.more, pauses.careful) : pauses.stuck
        }
        let isCareful = QuickWords.mayGrow(steps, said: words, apps: apps) || steps.contains { step in
            switch step {
            case .find, .quick(.lockMac), .quick(.mac(.quit)), .quick(.mac(.displayOff)): true
            default: false
            }
        }
        // A text goes on after a breath more often than not, and half of it on the phone is of no use.
        let isText = steps.contains { if case .quick(.textToPhone) = $0 { true } else { false } }
        if isText { return isFinal ? pauses.more : pauses.stuck }
        if !isFinal { return isCareful ? pauses.stuck : pauses.settled }
        return isCareful ? pauses.careful : pauses.clear
    }

    /// What the model gets: the whole request, or what is left of it after the first steps.
    func question(for words: String) -> String {
        guard let clarification else { return before.isEmpty ? words : join(before, words) }
        let turn = ["previous": before, "question": clarification, "answer": words]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(turn) else { return "" }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    /// Saves time while the person still talks or pauses. It only thinks ahead, and does nothing.
    private func getReady(for words: String, isFinal: Bool) {
        let question = question(for: words)
        if early?.request != question { stopAsking() }
        guard isFinal, early == nil, !words.isEmpty, !WakeName.isGoodbye(words), !QuickWords.isUnfinished(words),
              quickSteps(for: words) == nil
        else { return }
        early = (question, nil)
        ask(question)
    }
}
