import Core
import CoreGraphics
import Foundation

/// Turns the mouse and the trackpad of this Mac into one finger on the phone.
@MainActor
public final class MirrorPointer {
    public enum Phase: Sendable {
        case began, moved, ended
        /// The wheel of a mouse has no beginning and no end.
        case wheel
    }

    private let send: (TouchInput) -> Void
    private let now: () -> ContinuousClock.Instant
    private let pause: Duration
    private var isDown = false
    private var lastMove: ContinuousClock.Instant?
    /// Where the finger is that scrolls, and where it came down.
    private var scroll: (start: CGPoint, now: CGPoint)?
    /// How far it would have gone, while it is too little to put the finger down.
    private var tryScroll = CGVector.zero
    private var ending: Task<Void, Never>?

    /// More often than this, the phone could not show it anyway.
    private static let interval = Duration.milliseconds(12)
    /// This share of the screen is more than Android still takes for a tap.
    private static let surely = 0.025

    /// `pause` is how long a wheel has to rest until the finger lifts.
    public init(
        pause: Duration = .milliseconds(90), now: @escaping () -> ContinuousClock.Instant = { .now },
        send: @escaping (TouchInput) -> Void
    ) {
        self.pause = pause
        self.now = now
        self.send = send
    }

    /// All places are shares of the phone's screen, from the top left.
    public func press(_ place: CGPoint) {
        endScroll()
        isDown = true
        send(.press(.init(place)))
    }

    public func drag(_ place: CGPoint) {
        guard isDown else { return }
        move(place)
    }

    public func release(_ place: CGPoint) {
        guard isDown else { return }
        isDown = false
        lastMove = nil
        send(.release(.init(place)))
    }

    /// Two fingers on the trackpad are one finger that drags on the phone. It flings by itself at the end.
    public func scroll(by step: CGVector, at place: CGPoint, _ phase: Phase) {
        guard !isDown else { return }
        ending?.cancel()
        if phase == .ended { return endScroll() }
        if let before = scroll {
            go(on: before, by: step)
        } else {
            tryScroll.dx += step.dx
            tryScroll.dy += step.dy
            // A finger that hardly moves is a tap on the phone, and would open whatever is there.
            guard hypot(tryScroll.dx, tryScroll.dy) > Self.surely else { return }
            let start = CGPoint(x: min(max(place.x, 0.1), 0.9), y: min(max(place.y, 0.1), 0.9))
            send(.press(.init(start)))
            go(on: (start, start), by: tryScroll)
        }
        guard phase == .wheel else { return }
        ending = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            if !Task.isCancelled { self?.endScroll() }
        }
    }

    private func go(on before: (start: CGPoint, now: CGPoint), by step: CGVector) {
        let room = CGRect(x: 0.03, y: 0.03, width: 0.94, height: 0.94)
        let start = before.start
        var next = CGPoint(x: before.now.x + step.dx, y: before.now.y + step.dy)
        if !room.contains(next), before.now != before.start {
            // The edge is reached, so the finger comes back to where it began.
            send(.release(.init(before.now)))
            lastMove = nil
            send(.press(.init(start)))
            next = CGPoint(x: start.x + step.dx, y: start.y + step.dy)
        }
        next.x = min(max(next.x, room.minX), room.maxX)
        next.y = min(max(next.y, room.minY), room.maxY)
        scroll = (start, next)
        move(next)
    }

    private func endScroll() {
        tryScroll = .zero
        guard let last = scroll else { return }
        scroll = nil
        lastMove = nil
        send(.release(.init(last.now)))
    }

    private func move(_ place: CGPoint) {
        // The next one, or the finger that lifts, says where it is.
        if let lastMove, now() - lastMove < Self.interval { return }
        lastMove = now()
        send(.move(.init(place)))
    }
}

private extension TouchInput.Place {
    init(_ point: CGPoint) { self.init(across: point.x, down: point.y) }
}
