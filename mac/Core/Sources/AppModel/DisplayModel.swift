import Core
import Foundation
import Observation
import os

/// The phone as one more display for this Mac. The person starts it here, and either side can end it.
@MainActor @Observable
public final class DisplayModel {
    public enum State: Equatable, Sendable {
        case off
        /// The phone opens its display, or waits for a tap.
        case asking
        case showing
    }

    /// What this needs from macOS. A test can stand in for it.
    public struct Hooks: Sendable {
        let mayRecord: @MainActor @Sendable () -> Bool
        let make: @MainActor @Sendable (DisplayRequest) async throws -> any ScreenSource

        /// `mayRecord` also has macOS ask the person the first time. `make` adds the display.
        public init(
            mayRecord: @escaping @MainActor @Sendable () -> Bool,
            make: @escaping @MainActor @Sendable (DisplayRequest) async throws -> any ScreenSource
        ) {
            self.mayRecord = mayRecord
            self.make = make
        }
    }

    public private(set) var state = State.off
    /// Why it did not work, until the next try.
    public private(set) var problem: Notice?

    private let live: LivePhone
    private let hooks: Hooks
    private let patience: Duration
    private let logger = Logger(subsystem: AppInfo.name, category: "display")
    private var waiting: Task<Void, Never>?
    private var shown: Shown?

    public init(live: LivePhone, hooks: Hooks, patience: Duration = .seconds(60)) {
        self.live = live
        self.hooks = hooks
        self.patience = patience
    }

    public func ask() {
        guard state == .off else { return }
        problem = nil
        // Without this, the phone would only show black.
        guard hooks.mayRecord() else { return problem = .mayNotRecord }
        guard live.askForDisplay(true) else { return }
        state = .asking
        waiting = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            if !Task.isCancelled, self?.state == .asking { self?.close() }
        }
    }

    public func close() {
        guard state != .off else { return }
        live.askForDisplay(false)
        waiting?.cancel()
        state = .off
        let shown = shown
        self.shown = nil
        Task { await shown?.close() }
    }

    /// Makes the display for the phone. Nil if nobody has asked for it, or if macOS refuses.
    public func open(_ request: DisplayRequest) async -> (any ScreenSource)? {
        guard state == .asking else { return nil }
        waiting?.cancel()
        state = .showing
        do {
            let source = try await hooks.make(request)
            let shown = Shown(source: source) { [weak self] ended in await self?.ended(ended) }
            // The person may have changed their mind meanwhile.
            guard state == .showing else {
                await source.close()
                return nil
            }
            self.shown = shown
            return shown
        } catch {
            logger.error("Could not add the display: \(error)")
            close()
            problem = .noDisplay
            return nil
        }
    }

    private func ended(_ ended: Shown) {
        guard shown === ended else { return }
        close()
    }
}

/// Passes everything on, and says when it is over.
private final class Shown: ScreenSource {
    private let source: any ScreenSource
    private let onClose: @Sendable (Shown) async -> Void
    private let isClosed = Locked(false)

    init(source: any ScreenSource, onClose: @escaping @Sendable (Shown) async -> Void) {
        self.source = source
        self.onClose = onClose
    }

    func next() async -> ScreenPart? {
        isClosed.with { $0 } ? nil : await source.next()
    }

    func close() async {
        guard isClosed.with({ wasClosed in defer { wasClosed = true }; return !wasClosed }) else { return }
        await source.close()
        await onClose(self)
    }
}

extension Notice {
    static let mayNotRecord = Notice(
        title: "macOS needs your OK",
        nextStep: "Allow \(AppInfo.name) under Screen & System Audio Recording in System Settings, then try again. "
            + "It records only the extra display that your phone shows."
    )
    static let noDisplay = Notice(
        title: "The display couldn't be added",
        nextStep: "Try again. If it keeps happening, this version of macOS may not allow it any more."
    )
}
