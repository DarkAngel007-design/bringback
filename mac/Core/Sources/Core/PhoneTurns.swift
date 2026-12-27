import Foundation

/// Which of the saved phones this Mac uses. The others keep a quiet line open and wait for their turn.
public final class PhoneTurns: Sendable {
    public enum Event: Equatable, Sendable {
        /// The person on this phone wants it to be the one in use.
        case take(Fingerprint)
        /// The person has unpaired on this phone while it was waiting.
        case left(Fingerprint)
        /// This is the waiting phone's key in iroh.
        case anywhere(Fingerprint, String)
        /// Another set of phones is waiting now.
        case waitingChanged
    }

    private struct Line: Sendable {
        let id: UUID
        let say: @Sendable (String) -> Void
        let hangUp: @Sendable () -> Void
    }

    private let current: @Sendable () -> Fingerprint?
    private let lines = Locked<[Fingerprint: Line]>([:])
    private let more: AsyncStream<Event>.Continuation
    /// For one listener.
    public let events: AsyncStream<Event>

    /// `current` says which phone is in use.
    public init(current: @escaping @Sendable () -> Fingerprint?) {
        self.current = current
        (events, more) = AsyncStream.makeStream()
    }

    /// The saved phones that are in reach, and not in use.
    public var waiting: Set<Fingerprint> { lines.with { Set($0.keys) } }

    /// Call after another phone was put in use. If that one waits, it comes back at once on a line of its own.
    public func changed() {
        guard let phone = current(), let line = lines.with({ $0[phone] }) else { return }
        line.say(LiveMessage.turn(isActive: true))
        line.hangUp()
    }

    /// Tells a waiting phone that it is not saved any more, and hangs up.
    public func forget(_ phone: Fingerprint) {
        if let line = lines.with({ $0.removeValue(forKey: phone) }) {
            line.say(LiveMessage.write("pair.end", [:]))
            line.hangUp()
        }
        more.yield(.waitingChanged)
    }

    /// Tells a waiting phone whether it may come from anywhere, and how it finds this Mac.
    @discardableResult
    public func sayAnywhere(id: String?, to phone: Fingerprint) -> Bool {
        guard let line = lines.with({ $0[phone] }) else { return false }
        line.say(LiveMessage.anywhereReply(id: id))
        return true
    }

    // MARK: Called by the server

    func isActive(_ phone: Fingerprint) -> Bool { current() == phone }

    func opened(
        by phone: Fingerprint, say: @escaping @Sendable (String) -> Void, hangUp: @escaping @Sendable () -> Void
    ) -> UUID {
        let line = Line(id: UUID(), say: say, hangUp: hangUp)
        // The newest counts, as with the phone in use.
        lines.with { lines in
            defer { lines[phone] = line }
            return lines[phone]
        }?.hangUp()
        more.yield(.waitingChanged)
        return line.id
    }

    func closed(_ line: UUID, by phone: Fingerprint) {
        let wasThere = lines.with { lines in
            guard lines[phone]?.id == line else { return false }
            lines[phone] = nil
            return true
        }
        if wasThere { more.yield(.waitingChanged) }
    }

    /// Everything else that a waiting phone says is not for now.
    func received(_ message: LiveMessage, from phone: Fingerprint) {
        switch message {
        case .take: more.yield(.take(phone))
        case .unpaired: more.yield(.left(phone))
        case .anywhere(let id): more.yield(.anywhere(phone, id))
        default: break
        }
    }

    /// The waiting phone has said it with a request of its own.
    func left(_ phone: Fingerprint) { more.yield(.left(phone)) }
}
