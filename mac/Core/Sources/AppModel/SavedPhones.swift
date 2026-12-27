import Core
import Foundation
import Observation

/// The saved phones as the menu shows them, and what those that wait have to say.
@MainActor @Observable
public final class SavedPhones {
    /// Saved phones that are in reach, but not in use.
    public private(set) var waiting: Set<Fingerprint> = []

    private let turns: PhoneTurns
    private let pairing: PairingModel
    private var following: Task<Void, Never>?

    /// `heard` gets the iroh key of a waiting phone.
    public init(
        turns: PhoneTurns, pairing: PairingModel, heard: @escaping @MainActor (String, Fingerprint) -> Void
    ) {
        self.turns = turns
        self.pairing = pairing
        pairing.onUnpaired = { [turns] in turns.forget($0) }
        following = Task { [weak self, turns] in
            for await event in turns.events {
                switch event {
                // Its person holds it in the hand, and it is paired. That is as good as a click here.
                case .take(let phone): self?.pairing.use(phone)
                case .left(let phone): self?.pairing.phoneLeft(phone)
                case .anywhere(let phone, let id): heard(id, phone)
                case .waitingChanged: self?.waiting = turns.waiting
                }
            }
        }
    }
}
