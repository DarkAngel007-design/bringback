import Foundation

public enum PairingError: Error, Equatable {
    /// The Mac is not on a network, so no phone could reach it.
    case noNetwork
    case alreadyOpen
    /// No phone is waiting for an answer.
    case nothingToConfirm
}

/// One attempt to pair, from showing the QR code to the person's answer.
///
/// It listens on its own port, which exists only while the attempt lasts. That port has to accept
/// an unknown phone, and keeping it apart means the main server never does.
public actor PairingSession {
    public enum Event: Equatable, Sendable {
        /// A phone scanned the code. Show both, and ask the person whether the digits match.
        case compare(name: String, code: String)
        case ended(Outcome)
    }

    public enum Outcome: Equatable, Sendable {
        case paired(PairedPhone)
        case declined
        case expired
        case notSaved
    }

    private enum State {
        case waiting
        case comparing(PairedPhone)
        case ended(PairReply, device: Fingerprint?)
    }

    /// What to show the person, in order. It finishes when the attempt ends.
    public nonisolated let events: AsyncStream<Event>

    private let identity: DeviceIdentity
    private let phones: PairedPhones
    private let lifetime: Duration
    private let log: @Sendable (String) -> Void
    private let secret = PairingSecret()
    private let show: AsyncStream<Event>.Continuation
    private var state = State.waiting
    private var server: LinkServer?
    private var deadline: Task<Void, Never>?
    private var waiting: [CheckedContinuation<PairReply, Never>] = []

    /// `lifetime` limits the wait for a scan, and then again the wait for the person's answer.
    public init(
        identity: DeviceIdentity,
        phones: PairedPhones,
        lifetime: Duration = .seconds(120),
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.identity = identity
        self.phones = phones
        self.lifetime = lifetime
        self.log = log
        (events, show) = AsyncStream.makeStream()
    }

    /// Starts listening and returns what the QR code should say.
    public func open(hosts: [String]? = nil, bindTo address: String = "0.0.0.0") async throws -> PairingOffer {
        guard server == nil else { throw PairingError.alreadyOpen }
        let hosts = try hosts ?? LocalAddress.reachable()
        guard !hosts.isEmpty else { throw PairingError.noNetwork }
        let server = LinkServer(
            identity: identity, limits: .init(isOpenToAll: true), log: log, isTrusted: { _ in true }, handler: answer
        )
        self.server = server
        let port = try await server.start(host: address)
        startDeadline()
        return PairingOffer(hosts: Array(hosts.prefix(8)), port: port, key: identity.fingerprint, secret: secret.hex)
    }

    /// The person says the digits match. Only now is the phone trusted, and used from now on.
    public func confirm() throws {
        guard case .comparing(let phone) = state else { throw PairingError.nothingToConfirm }
        do {
            try phones.add(phone)
        } catch {
            end(.notSaved, telling: .notSaved)
            throw error
        }
        end(.paired(phone), telling: .paired)
    }

    /// The person says the digits differ, or closes the window.
    public func decline() {
        end(.declined, telling: .declined)
    }

    private func answer(_ request: LinkRequest) async -> LinkReply {
        switch (request.method, request.path) {
        case ("POST", "/v1/pair"): receive(await request.body.message(), from: request.device).http
        case ("GET", "/v1/pair"): await result(for: request.device).http
        default: LinkReply(status: 404)
        }
    }

    /// A phone sends the secret. The first one to get it right is the only one that can use it.
    private func receive(_ body: Data?, from device: Fingerprint) -> PairReply {
        guard let message = body.flatMap(PairRequest.init(json:)) else { return .badRequest }
        guard secret.matches(message.secret) else { return .wrongSecret }
        switch state {
        case .waiting:
            state = .comparing(PairedPhone(fingerprint: device, name: message.name))
            startDeadline()
            let code = secret.code(mac: identity.fingerprint, phone: device)
            show.yield(.compare(name: message.name, code: code))
            return .compare
        case .comparing(let phone):
            // The same phone may ask again if it lost the first reply.
            return phone.fingerprint == device ? .compare : .alreadyUsed
        case .ended(let reply, let owner):
            return owner == nil || owner == device ? reply : .alreadyUsed
        }
    }

    /// The accepted phone waits here until the person answers.
    private func result(for device: Fingerprint) async -> PairReply {
        switch state {
        case .comparing(let phone) where phone.fingerprint == device:
            await withCheckedContinuation { waiting.append($0) }
        case .ended(let reply, let owner) where owner == device:
            reply
        default:
            .wrongSecret
        }
    }

    private func startDeadline() {
        deadline?.cancel()
        deadline = Task {
            try? await Task.sleep(for: lifetime)
            // Cancelled means another deadline replaced this one, or the attempt already ended.
            if !Task.isCancelled { end(.expired, telling: .expired) }
        }
    }

    private func end(_ outcome: Outcome, telling reply: PairReply) {
        let device: Fingerprint?
        switch state {
        case .waiting: device = nil
        case .comparing(let phone): device = phone.fingerprint
        case .ended: return
        }
        state = .ended(reply, device: device)
        deadline?.cancel()
        waiting.forEach { $0.resume(returning: reply) }
        waiting = []
        show.yield(.ended(outcome))
        show.finish()
        closeSoon()
    }

    /// Leaves a few seconds for the phone to hear the answer, even if it has to ask again.
    private func closeSoon() {
        Task {
            try? await Task.sleep(for: .seconds(5))
            do {
                try await server?.stop()
            } catch {
                log("Could not close the pairing port: \(error)")
            }
        }
    }
}
