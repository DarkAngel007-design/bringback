import Core
import Foundation

/// Correcting a request with the keyboard. The steps themselves cannot be written by hand, because only a plan that was
/// made and checked may run. So the words change, and a new plan comes from them.
extension VoiceModel {
    /// Whether there is something to correct on screen.
    public var canEdit: Bool {
        switch screen {
        case .planning, .review, .plan, .cannotDo, .failed: !wish.isEmpty
        case .idle, .hearing, .doing, .question, .editing: false
        }
    }

    /// The plan on screen is gone from here on, so nobody can say yes to it any more.
    public func edit() {
        guard canEdit else { return }
        let words = wish
        acting?.cancel()
        reset()
        screen = .editing(words)
    }

    /// The person has typed what they want.
    public func submit(_ typed: String) {
        let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .editing = screen, !words.isEmpty else { return }
        apps = hands.apps
        // Whatever stands there now is wanted, also if it was tried before.
        handled = nil
        finish(words)
    }
}
