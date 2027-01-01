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
        /// This is the phone's key in iroh.
        case anywhere(String)
        case battery(PhoneBattery)
        case input(token: String, ControlInput)
    }

    private struct State: Sendable {
        var line: UUID?
        var address: PhoneAddress?
        var lastAddress: PhoneAddress?
        var hangUp: (@Sendable () -> Void)?
        var say: (@Sendable (String) -> Void)?
        var tunnel: (@Sendable (_ source: Int) -> PhoneAddress?)?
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

    /// For a phone that comes through a tunnel, which looks as if it were on this Mac. `find` gets the
    /// port that it seems to come from, and knows the way back if that is the tunnel's.
    public func throughTunnel(_ find: (@Sendable (_ source: Int) -> PhoneAddress?)?) {
        state.with { $0.tunnel = find }
    }

    /// Tells the phone something on the open line. Returns false if there is none.
    @discardableResult
    func say(_ type: String, _ body: [String: Any], job: String? = nil) -> Bool {
        guard let say = state.with({ $0.address == nil ? nil : $0.say }) else { return false }
        say(LiveMessage.write(type, body, job: job))
        return true
    }

    /// Whether the phone may come from anywhere, and how it finds this Mac.
    /// Returns false if the phone is not here to hear it.
    @discardableResult
    public func sayAnywhere(id: String?) -> Bool {
        say(LiveMessage.anywhereReply(id: id))
    }

    /// The person has unpaired on this Mac. Returns false if the phone is not here to hear it.
    @discardableResult
    public func sayUnpaired() -> Bool { say("pair.end", [:]) }

    /// The phone has said it with a request of its own, because it had no open line.
    func leave() { state.with { $0.tell(.unpaired) } }

    private func say(_ text: String) -> Bool {
        guard let say = state.with({ $0.address == nil ? nil : $0.say }) else { return false }
        say(text)
        return true
    }

    /// Another phone is in use from now on, so this one starts again and waits.
    public func hangUp() { state.with { $0.hangUp }?() }

    /// Asks for the phone's screen, or says that nobody wants it any more. Returns false if the phone is not here.
    @discardableResult
    public func askForScreen(_ isWanted: Bool) -> Bool {
        say("screen.ask", ["wanted": isWanted])
    }

    /// Asks how full the phone is. It answers now and whenever that changes, until the line ends.
    /// Returns false if the phone is not here.
    @discardableResult
    public func askForBattery() -> Bool { say("battery.ask", [:]) }

    /// Does this on the phone. It obeys only while it shows its screen here.
    @discardableResult
    public func touch(_ input: TouchInput) -> Bool { say("touch.input", input.body) }

    /// Asks the phone to be a display, or says that it is over. Returns false if the phone is not here.
    @discardableResult
    public func askForDisplay(_ isWanted: Bool) -> Bool {
        say("display.ask", ["wanted": isWanted])
    }

    /// Tells the phone that controls this Mac whether the lock screen is there, and whether the displays are black.
    @discardableResult
    public func sayControl(isLocked: Bool, isCovered: Bool) -> Bool {
        say("control.state", ["locked": isLocked, "curtain": isCovered])
    }

    // MARK: Called by the server

    func opened(
        hangUp: @escaping @Sendable () -> Void, say: @escaping @Sendable (String) -> Void = { _ in }
    ) -> UUID {
        let id = UUID()
        let older = state.with { state in
            defer {
                state.line = id
                state.hangUp = hangUp
                state.say = say
                if state.address != nil { state.tell(.gone) }
                state.address = nil
            }
            return state.hangUp
        }
        older?()
        return id
    }

    /// Returns false if this line does not count any more, or says something out of order.
    func received(_ message: LiveMessage, on line: UUID, from host: String, source: Int = 0) -> Bool {
        state.with { state in
            guard state.line == line else { return false }
            if case .ready(let port) = message {
                let address = state.tunnel?(source) ?? PhoneAddress(host: host, port: port)
                state.address = address
                state.lastAddress = address
                state.tell(.here(address))
                return true
            }
            guard state.address != nil else { return false }
            switch message {
            // It is in use already.
            case .take: break
            case .unpaired: state.tell(.unpaired)
            case .anywhere(let id): state.tell(.anywhere(id))
            case .battery(let battery): state.tell(.battery(battery))
            case .input(let token, let input): state.tell(.input(token: token, input))
            default: state.tell(.drag(message))
            }
            return true
        }
    }

    func closed(_ line: UUID) {
        state.with { state in
            guard state.line == line else { return }
            state.line = nil
            state.hangUp = nil
            state.say = nil
            if state.address != nil { state.tell(.gone) }
            state.address = nil
        }
    }
}

/// A value that only one thread at a time can touch.
package final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    package init(_ value: Value) { self.value = value }

    package func with<Result>(_ use: (inout Value) throws -> Result) rethrows -> Result {
        try lock.withLock { try use(&value) }
    }
}
