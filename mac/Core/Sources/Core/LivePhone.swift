import Foundation

/// Where a phone can be reached right now.
public struct PhoneAddress: Equatable, Sendable {
    public let host: String
    public let port: Int

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }
}

/// The open line that the paired phone holds to this Mac.
///
/// It says whether the phone is there, and where files for it go. If the phone connects twice, the
/// newest line counts, because the older one is usually a connection that broke without a word.
public final class LivePhone: Sendable {
    public enum Event: Equatable, Sendable {
        case here(PhoneAddress)
        case gone
        case drag(LiveMessage)
        /// The person has unpaired on the phone.
        case unpaired
    }

    private struct State: Sendable {
        var line: UUID?
        var address: PhoneAddress?
        var lastAddress: PhoneAddress?
        var hangUp: (@Sendable () -> Void)?
        var listeners: [UUID: AsyncStream<Event>.Continuation] = [:]

        func tell(_ event: Event) {
            for listener in listeners.values { listener.yield(event) }
        }
    }

    private let state = Locked(State())

    public init() {}

    public var address: PhoneAddress? { state.with { $0.address } }

    /// Where it was before the line broke. It may still be there, without knowing where we are.
    public var lastAddress: PhoneAddress? { state.with { $0.lastAddress } }

    /// Starts with where the phone is now, if it is there. Every caller gets everything.
    public func events() -> AsyncStream<Event> {
        AsyncStream { continuation in
            let id = UUID()
            continuation.onTermination = { [weak self] _ in self?.state.with { $0.listeners[id] = nil } }
            state.with { state in
                state.listeners[id] = continuation
                if let address = state.address { continuation.yield(.here(address)) }
            }
        }
    }

    /// Call when the phone was removed or replaced, so nobody looks for the old one.
    public func forget() {
        state.with { $0.lastAddress = nil }
    }

    // MARK: Called by the server

    func opened(hangUp: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        let older = state.with { state in
            defer {
                state.line = id
                state.hangUp = hangUp
                if state.address != nil { state.tell(.gone) }
                state.address = nil
            }
            return state.hangUp
        }
        older?()
        return id
    }

    /// Returns false if this line does not count any more, or says something out of order.
    func received(_ message: LiveMessage, on line: UUID, from host: String) -> Bool {
        state.with { state in
            guard state.line == line else { return false }
            if case .ready(let port) = message {
                let address = PhoneAddress(host: host, port: port)
                state.address = address
                state.lastAddress = address
                state.tell(.here(address))
                return true
            }
            guard state.address != nil else { return false }
            state.tell(message == .unpaired ? .unpaired : .drag(message))
            return true
        }
    }

    func closed(_ line: UUID) {
        state.with { state in
            guard state.line == line else { return }
            state.line = nil
            state.hangUp = nil
            if state.address != nil { state.tell(.gone) }
            state.address = nil
        }
    }
}

/// A value that only one thread at a time can touch.
final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func with<Result>(_ use: (inout Value) throws -> Result) rethrows -> Result {
        try lock.withLock { try use(&value) }
    }
}
