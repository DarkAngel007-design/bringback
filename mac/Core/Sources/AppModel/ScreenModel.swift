import Core
import Foundation
import Observation

/// The phone's screen on this Mac. The person asks for it here, and says yes on the phone each time.
@MainActor @Observable
public final class ScreenModel {
    public enum State: Equatable, Sendable {
        case off
        /// The phone asks its person right now.
        case asking
        case showing
    }

    public private(set) var state = State.off
    /// Gets everything there is to draw.
    @ObservationIgnored public var onPart: ((ScreenPart) -> Void)?
    /// Called when a screen that was shown is over.
    @ObservationIgnored public var onEnd: (() -> Void)?

    private let live: LivePhone
    private let patience: Duration
    private var showing: UUID?
    private var waiting: Task<Void, Never>?

    /// `patience` is how long the phone may take to answer.
    public init(live: LivePhone, patience: Duration = .seconds(60)) {
        self.live = live
        self.patience = patience
    }

    public func ask() {
        guard state == .off, live.askForScreen(true) else { return }
        state = .asking
        waiting = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            if !Task.isCancelled, self?.state == .asking { self?.close() }
        }
    }

    /// The person has closed the window, or does not want to wait any longer. The phone stops as well.
    public func close() {
        guard state != .off else { return }
        live.askForScreen(false)
        end()
    }

    /// For the mouse and the keyboard over the phone's screen. Nothing happens while there is none.
    public func touch(_ input: TouchInput) {
        guard state == .showing else { return }
        live.touch(input)
    }

    /// Shows what the phone sends until it is over. Returns false if nobody has asked for it.
    public func show(_ feed: ScreenFeed) async -> Bool {
        guard state == .asking else { return false }
        waiting?.cancel()
        let id = UUID()
        showing = id
        state = .showing
        while let part = await feed.next(), showing == id {
            if part.kind != .alive { onPart?(part) }
        }
        if showing == id { end() }
        return true
    }

    private func end() {
        waiting?.cancel()
        let wasShowing = showing != nil
        showing = nil
        state = .off
        if wasShowing { onEnd?() }
    }
}
