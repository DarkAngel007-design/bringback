import Core
import Foundation

/// Moves the pointer and types on this Mac. A test can stand in for it.
@MainActor
public protocol MacInput {
    /// Whether macOS lets us. With `asks`, it also asks the person.
    func isAllowed(asks: Bool) -> Bool
    func perform(_ input: ControlInput)
}

/// The phone as pointer and keyboard. Everything it says has to come with the token of an open control.
@MainActor
public final class ControlModel {
    public let remote: RemoteModel
    private let input: any MacInput
    private let phone: @MainActor () -> PairedPhone?
    private var following: Task<Void, Never>?

    public init(
        remote: RemoteModel, live: LivePhone, input: any MacInput, phone: @escaping @MainActor () -> PairedPhone?
    ) {
        self.remote = remote
        self.input = input
        self.phone = phone
        let events = live.events()
        following = Task { [weak self] in
            // One after the other, in the order of the fingers.
            for await event in events {
                switch event {
                case .input(let token, let input): await self?.take(input, token: token)
                // Whatever was held must not stay held.
                case .gone: self?.input.perform(.release)
                default: break
                }
            }
        }
    }

    private func take(_ input: ControlInput, token: String) async {
        guard let phone = phone()?.fingerprint, await remote.gate.admits(token, from: phone, isUse: true)
        else { return }
        self.input.perform(input)
    }
}
