import Foundation

/// Lets only speech through to the recogniser, and notices at once when somebody stops talking.
///
/// By itself, macOS hands over words about once a second, and it can miss how a sentence begins. It works out what
/// it has as soon as it is told that a sentence is over. In a silent room, it has nothing to do at all.
public struct SpeechGate: Sendable {
    public enum Decision: Equatable, Sendable {
        /// Silence. Keep the sound for `lead`, in case somebody starts to talk.
        case hold
        /// Somebody talks. What was kept belongs to it, because the first letter is always quiet.
        case begin
        case goOn
        /// The sentence is over, or it goes on for so long that it has to be worked out in parts.
        case end
    }

    /// In seconds.
    public static let lead = 0.4
    static let pause = 0.25
    static let longest = 15.0
    /// Shorter than this, it is a click and no voice.
    static let shortest = 0.05

    private var floor: Float = 0.003
    private var loud = 0.0
    private var quiet = 0.0
    private var length = 0.0
    private var isOpen = false

    public init() {}

    /// `level` is how loud a piece of sound is, from 0 to 1, and `seconds` how long it is.
    public mutating func hear(_ level: Float, seconds: Double) -> Decision {
        // The room becomes quiet at once, and loud only slowly, or a long sentence would pass for the room.
        let share = Float(min(1, seconds * 6))
        floor = level < floor ? floor * (1 - share) + level * share : floor * (1 + 0.08 * Float(seconds))
        let isLoud = level > max(floor * 2.5, 0.002)
        if isLoud {
            loud += seconds
            quiet = 0
        } else {
            quiet += seconds
        }
        guard isOpen else {
            if !isLoud { loud = 0 }
            guard loud >= Self.shortest else { return .hold }
            (isOpen, length) = (true, 0)
            return .begin
        }
        length += seconds
        guard quiet >= Self.pause || length >= Self.longest else { return .goOn }
        // In the middle of a long speech, it stays open.
        if quiet >= Self.pause { (isOpen, loud) = (false, 0) } else { length = 0 }
        return .end
    }
}
