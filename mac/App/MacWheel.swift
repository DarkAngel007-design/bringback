import AppKit

/// Scrolls by whole points, however slowly the fingers move.
///
/// The events say nothing of a gesture that begins and ends, as those of a real trackpad do. In a test, views
/// did not follow such events from an app, and followed these exactly.
@MainActor
final class MacWheel {
    /// What was too little for a whole point counts for the next time, or slow fingers would not scroll.
    private var rest = CGVector.zero

    func roll(across: Double, down: Double) {
        rest.dx += across
        rest.dy += down
        let step = CGVector(dx: rest.dx.rounded(.towardZero), dy: rest.dy.rounded(.towardZero))
        guard step != .zero else { return }
        rest.dx -= step.dx
        rest.dy -= step.dy
        let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(step.dy), wheel2: Int32(step.dx),
            wheel3: 0
        )
        event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event?.post(tap: .cghidEventTap)
    }
}
