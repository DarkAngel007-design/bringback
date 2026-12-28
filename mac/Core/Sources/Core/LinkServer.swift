import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOWebSocket

/// Accepts connections from devices that pass `isTrusted`, and refuses everyone else.
public actor LinkServer {
    private let identity: DeviceIdentity
    private let isTrusted: TrustCheck
    private let limits: Limits
    private let log: @Sendable (String) -> Void
    private let live: LivePhone?
    private let turns: PhoneTurns?
    private let handler: RequestHandler
    private var channel: (any Channel)?
    private let connections: OpenConnections

    struct Limits: Sendable {
        /// Time to finish the TLS handshake and start asking.
        var connect: TimeAmount = .seconds(10)
        /// Longest pause while the rest of a request arrives.
        var silence: TimeAmount = .seconds(30)
        /// Longest silence on the phone's open line.
        var liveSilence: TimeAmount = .seconds(60)
        /// How many may be on their way in at once, before their key is checked. The phone needs a few.
        var mostComing = 48
        /// While pairing, every key may ask. Then a key says nothing, and everybody counts as on the way in.
        var isOpenToAll = false
    }

    /// The main server, for the paired phone. It takes files if there is a `receiver`, and answers
    /// `GET /v1/hello`, which proves the link works. With `live`, the phone can keep a line open.
    ///
    /// `jobs` shows the agent's job to a phone with an open remote.
    /// `remote` decides about the phone as a remote. Without it, there is none.
    /// `takeText` gets what the phone sends to the clipboard. Without it, text is refused.
    ///
    /// `pictures` shows the phone's screen here, and this Mac on the phone.
    ///
    /// `turns` says which of the trusted phones is in use. The others are refused, except for unpairing.
    ///
    /// `log` receives short messages about refused connections. They never hold keys or content.
    public init(
        identity: DeviceIdentity,
        receiver: FileReceiver? = nil,
        live: LivePhone? = nil,
        takeText: (@Sendable (SentText) async -> Void)? = nil,
        remote: RemoteGate? = nil,
        jobs: JobDesk? = nil,
        pictures: PictureDesk = PictureDesk(),
        turns: PhoneTurns? = nil,
        log: @escaping @Sendable (String) -> Void = { _ in },
        isTrusted: @escaping TrustCheck
    ) {
        self.init(
            identity: identity, limits: Limits(), live: live, turns: turns, log: log, isTrusted: isTrusted
        ) { request in
            if let turns, !turns.isActive(request.device) { return await Self.answerWaiting(request, turns) }
            if request.method == "GET", request.path == "/v1/hello" { return LinkReply(status: 200, json: ["v": 1]) }
            if let live, request.method == "POST", request.path == "/v1/unpair" {
                guard let json = await request.body.message(), LiveMessage(json: json) == .unpaired
                else { return LinkReply(status: 400) }
                // Unpairing hangs up on the phone, so it gets its answer first.
                Task {
                    try? await Task.sleep(for: .milliseconds(200))
                    live.leave()
                }
                return LinkReply(status: 200, json: ["v": 1])
            }
            if let takeText, request.method == "POST", request.path == "/v1/text" {
                guard let message = await request.body.message(upTo: SentText.longestMessage),
                      let sent = SentText(json: message)
                else { return LinkReply(status: 400) }
                await takeText(sent)
                return LinkReply(status: 200, json: ["v": 1])
            }
            if let reply = await pictures.answer(request, mac: identity.fingerprint) { return reply }
            if let remote, request.method == "POST", request.path == "/v1/remote" {
                return await remote.answer(
                    request.body.message(), from: request.device, mac: identity.fingerprint,
                    knowsQuick: request.headers.first(name: "Remote") == "2"
                )
            }
            if let jobs, request.path == "/v1/job" { return await jobs.answer(request) }
            return await receiver?.answer(request) ?? LinkReply(status: 404)
        }
    }

    init(
        identity: DeviceIdentity,
        limits: Limits,
        live: LivePhone? = nil,
        turns: PhoneTurns? = nil,
        log: @escaping @Sendable (String) -> Void,
        isTrusted: @escaping TrustCheck,
        handler: @escaping RequestHandler
    ) {
        self.identity = identity
        self.limits = limits
        self.live = live
        self.turns = turns
        self.log = log
        self.isTrusted = isTrusted
        self.handler = handler
        connections = OpenConnections(mostComing: limits.mostComing)
    }

    /// Starts listening and returns the port. Port 0 picks a free one.
    public func start(host: String = "127.0.0.1", port: Int = 0) async throws -> Int {
        guard channel == nil else { throw LinkError.alreadyRunning }
        let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [identity, isTrusted, limits, live, turns, log, handler, connections] channel in
                channel.eventLoop.makeCompletedFuture {
                    connections.add(channel)
                    let pipeline = channel.pipeline.syncOperations
                    try pipeline.addHandler(LinkTLS.serverHandler(identity: identity, isTrusted: isTrusted))
                    let connecting = Watchdog(channel: channel, limit: limits.connect) {
                        log("Closed a connection that took too long to connect or ask")
                    }
                    connecting.arm()
                    let first = try Self.awaitFirstRequest(on: channel, allowsLive: live != nil)
                    Task {
                        do {
                            let incoming = try await first.get()
                            if !limits.isOpenToAll { connections.isIn(channel) }
                            switch incoming {
                            case .request(let stream):
                                await LinkConnection(stream: stream, limits: limits, log: log, handler: handler)
                                    .serve(connecting: connecting)
                            case .live(let stream):
                                connecting.disarm()
                                guard let live else { return }
                                await LiveLine(stream: stream, limits: limits, log: log, phone: live, turns: turns)
                                    .serve()
                            }
                        } catch {
                            connecting.disarm()
                            log("Refused or lost a connection: \(error)")
                        }
                    }
                }
            }
            .bind(host: host, port: port)
            .get()
        self.channel = channel
        guard let port = channel.localAddress?.port else { throw LinkError.noPort }
        return port
    }

    /// A phone that waits can only leave. It has to take its turn before anything else.
    private static func answerWaiting(_ request: LinkRequest, _ turns: PhoneTurns) async -> LinkReply {
        guard request.method == "POST", request.path == "/v1/unpair" else { return LinkReply(status: 409) }
        guard let json = await request.body.message(), LiveMessage(json: json) == .unpaired
        else { return LinkReply(status: 400) }
        turns.left(request.device)
        return LinkReply(status: 200, json: ["v": 1])
    }

    /// What a device wants with its connection. That is clear once its first request has arrived.
    private enum Incoming: Sendable {
        case request(LinkConnection.Stream)
        case live(LiveLine.Stream)
    }

    private static func awaitFirstRequest(
        on channel: any Channel, allowsLive: Bool
    ) throws -> EventLoopFuture<Incoming> {
        let live = NIOTypedWebSocketServerUpgrader<Incoming>(
            maxFrameSize: LiveMessage.longest,
            shouldUpgrade: { channel, head in
                channel.eventLoop.makeSucceededFuture(allowsLive && head.uri == LiveLine.path ? [:] : nil)
            },
            upgradePipelineHandler: { channel, _ in
                channel.eventLoop.makeCompletedFuture {
                    .live(try LiveLine.Stream(wrappingChannelSynchronously: channel))
                }
            }
        )
        let upgrades = NIOTypedHTTPServerUpgradeConfiguration<Incoming>(
            upgraders: [live],
            notUpgradingCompletionHandler: { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(ByteBufferParts<HTTPResponseHead>())
                    return .request(try LinkConnection.Stream(wrappingChannelSynchronously: channel))
                }
            }
        )
        var configuration = NIOUpgradableHTTPServerPipelineConfiguration(upgradeConfiguration: upgrades)
        // One request per connection, so there is nothing to queue up.
        configuration.enablePipelining = false
        return try channel.pipeline.syncOperations.configureUpgradableHTTPServerPipeline(configuration: configuration)
    }

    /// Stops accepting connections. Requests already being answered can finish.
    public func stop() async throws {
        try await channel?.close()
        channel = nil
    }

    /// Hangs up on everyone, and goes on listening. For when another phone is in use, or one is trusted no longer.
    public func hangUpAll() { connections.closeAll() }

    /// Stops at once, and hangs up on everyone. For when no phone is trusted any more.
    public func cutOff() async throws {
        try await stop()
        connections.closeAll()
    }
}
