import Foundation
import Observation

/// Makes sure we say why before macOS asks for access to the local network.
///
/// Sending and receiving both need that access, and the person should be told only once.
@MainActor @Observable
public final class NetworkAccess {
    /// True while the explanation should be on screen.
    public private(set) var isAsking = false
    /// True if the person, or an earlier answer, does not allow it.
    public internal(set) var isBlocked = false

    private static let key = "hasExplainedLocalNetwork"
    private let defaults: UserDefaults
    private var waiting: [@MainActor () -> Void] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Runs `action` now, or once the person has read the explanation.
    func whenExplained(_ action: @escaping @MainActor () -> Void) {
        if defaults.bool(forKey: Self.key) {
            action()
        } else {
            waiting.append(action)
            isAsking = true
        }
    }

    /// The person has read it and wants to go on.
    public func proceed() {
        defaults.set(true, forKey: Self.key)
        isAsking = false
        let actions = waiting
        waiting = []
        actions.forEach { $0() }
    }
}
