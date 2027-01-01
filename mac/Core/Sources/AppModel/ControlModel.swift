import Core
import Foundation
import Observation
import os

/// Moves the pointer and types on this Mac. A test can stand in for it.
@MainActor
public protocol MacInput {
    /// Whether macOS lets us. With `asks`, it also asks the person.
    func isAllowed(asks: Bool) -> Bool
    func perform(_ input: ControlInput)
    /// Places are on this display from now on. 0 is the main one.
    func look(at display: Int)
    /// Lights up a dark display.
    func wake()
}

/// The phone as pointer and keyboard. Everything it says has to come with the token of an open control.
@MainActor @Observable
public final class ControlModel {
    /// What macOS does not allow yet, although the person has allowed the phone.
    public private(set) var problem: Notice?
    public func refreshPermissions() {
        if problem == .mayNotPoint, input.isAllowed(asks: false) { problem = nil }
        if problem == .mayNotRecord, screen.mayRecord() {
            problem = input.isAllowed(asks: false) ? nil : .mayNotPoint
        }
    }

    public let remote: RemoteModel
    /// Takes a picture of a part of a display and sends it to the phone.
    @ObservationIgnored public var onSnip: (@MainActor (SnipRequest) async throws -> Void)?
    private let live: LivePhone
    private let screen: DisplayModel.Hooks
    private let input: any MacInput
    private let phone: @MainActor () -> PairedPhone?
    private var following: Task<Void, Never>?
    private let logger = Logger(subsystem: AppInfo.name, category: "control")

    public init(
        remote: RemoteModel, live: LivePhone, input: any MacInput, screen: DisplayModel.Hooks,
        phone: @escaping @MainActor () -> PairedPhone?
    ) {
        self.remote = remote
        self.live = live
        self.input = input
        self.screen = screen
        self.phone = phone
        // The page on the phone may close in the middle of a drag. Nobody would let go of the button any more.
        let closed = remote.onClosed
        remote.onClosed = {
            input.perform(.release)
            closed?()
        }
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

    /// The picture for the phone. Nil if macOS does not let us take it. It is not asked each time, because the
    /// person may be far away from its question.
    public func screen(_ request: DisplayRequest) async -> (any ScreenSource)? {
        problem = input.isAllowed(asks: false) ? nil : .mayNotPoint
        guard screen.mayRecord() else {
            problem = .mayNotRecord
            return nil
        }
        // Whoever wants to see it is away, and nothing else would light it up.
        input.wake()
        guard let shown = try? await screen.make(request) else { return nil }
        input.look(at: request.number)
        return shown
    }

    /// Sends a picture of this part of a display to the phone. False if macOS does not let us take it.
    public func snip(_ request: SnipRequest) async -> Bool {
        guard let onSnip else { return false }
        guard screen.mayRecord() else {
            problem = .mayNotRecord
            return false
        }
        do {
            try await onSnip(request)
            return true
        } catch {
            logger.error("Could not take a picture of the screen: \(error)")
            return false
        }
    }

    /// Call when this Mac was locked or unlocked. The phone can then unlock it again, or go on.
    public func lockChanged(isLocked: Bool, isCovered: Bool) {
        if remote.isOpen { live.sayControl(isLocked: isLocked, isCovered: isCovered) }
    }

    private func take(_ input: ControlInput, token: String) async {
        guard let phone = phone()?.fingerprint, await remote.gate.admits(token, from: phone, isUse: true)
        else { return }
        self.input.perform(input)
    }
}

extension Notice {
    /// macOS shows an app as allowed also if it has another signature by now, and refuses it all the same.
    static let ifItIsOn = "If it is on already, remove it from that list with the minus button, and allow it again."

    public static let mayNotPoint = Notice(
        title: "Your phone can't move the pointer yet",
        nextStep: "Allow \(AppInfo.name) under Accessibility in System Settings. " + ifItIsOn
    )
}
