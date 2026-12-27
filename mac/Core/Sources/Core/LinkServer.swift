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
    private let handler: RequestHandler
    private var channel: (any Channel)?
    private let connections = OpenConnections()

    struct Limits: Sendable {
        /// Time to finish the TLS handshake and start asking.
        var connect: TimeAmount = .seconds(10)
        /// Longest pause while the rest of a request arrives.
        var silence: TimeAmount = .seconds(30)
        /// Longest silence on the phone's open line.
        var liveSilence: TimeAmount = .seconds(60)
    }

    /// The main server, for the paired phone. It takes files if there is a `receiver`, and answers
    /// `GET /v1/hello`, which proves the link works. With `live`, the phone can keep a line open.
    ///
    /// `jobs` shows the agent's job to a phone with an open remote.
    /// `remote` decides about the phone as a remote. Without it, there is none.
    /// `takeText` gets what the phone sends to the clipboard. Without it, text is refused.
    ///
    /// `takeScreen` shows the phone's screen until it is over, and returns false if nobody has asked for it.
    ///
    /// `giveDisplay` makes a display for the phone, and returns nil if nobody has asked for it.
    ///
    /// `log` receives short messages about refused connections. They never hold keys or content.
    public init(
        identity: DeviceIdentity,
        receiver: FileReceiver? = nil,
        live: LivePhone? = nil,
        takeText: (@Sendable (SentText) async -> Void)? = nil,
        remote: RemoteGate? = nil,
        jobs: JobDesk? = nil,
        takeScreen: (@Sendable (ScreenFeed) async -> Bool)? = nil,
        giveDisplay: (@Sendable (DisplayRequest) async -> (any ScreenSource)?)? = nil,
        log: @escaping @Sendable (String) -> Void = { _ in },
        isTrusted: @escaping TrustCheck
    ) {
        self.init(identity: identity, limits: Limits(), live: live, log: log, isTrusted: isTrusted) { request in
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
            if let takeScreen, request.method == "POST", request.path == "/v1/screen" {
                let wasWanted = await takeScreen(ScreenFeed { try await request.body.next() })
                return LinkReply(status: wasWanted ? 200 : 409, json: ["v": 1])
            }
            if let giveDisplay, request.method == "POST", request.path == "/v1/display" {
                guard let json = await request.body.message(), let wanted = DisplayRequest(json: json)
                else { return LinkReply(status: 400) }
                return await giveDisplay(wanted).map(LinkReply.init(showing:)) ?? LinkReply(status: 409)
            }
            if let remote, request.method == "POST", request.path == "/v1/remote" {
                return await remote.answer(request.body.message(), from: request.device, mac: identity.fingerprint)
            }
            if let jobs, request.path == "/v1/job" { return await jobs.answer(request) }
            return await receiver?.answer(request) ?? LinkReply(status: 404)
        }
    }

    init(
        identity: DeviceIdentity,
        limits: Limits,
        live: LivePhone? = nil,
        log: @escaping @Sendable (String) -> Void,
        isTrusted: @escaping TrustCheck,
        handler: @escaping RequestHandler
    ) {
        self.identity = identity
        self.limits = limits
        self.live = live
        self.log = log
        self.isTrusted = isTrusted
        self.handler = handler
    }

    /// Starts listening and returns the port. Port 0 picks a free one.
    public func start(host: String = "127.0.0.1", port: Int = 0) async throws -> Int {
        guard channel == nil else { throw LinkError.alreadyRunning }
        let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [identity, isTrusted, limits, live, log, handler, connections] channel in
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
                            switch try await first.get() {
                            case .request(let stream):
                                await LinkConnection(stream: stream, limits: limits, log: log, handler: handler)
                                    .serve(connecting: connecting)
                            case .live(let stream):
                                connecting.disarm()
                                guard let live else { return }
                                await LiveLine(stream: stream, limits: limits, log: log, phone: live).serve()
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

    /// Stops at once, and hangs up on everyone. For when a phone is no longer trusted.
    public func cutOff() async throws {
        try await stop()
        connections.closeAll()
    }
}

private final class OpenConnections: @unchecked Sendable {
    private let lock = NSLock()
    private var channels: [ObjectIdentifier: any Channel] = [:]

    func add(_ channel: any Channel) {
        let id = ObjectIdentifier(channel)
        lock.withLock { channels[id] = channel }
        channel.closeFuture.whenComplete { [self] _ in lock.withLock { channels[id] = nil } }
    }

    func closeAll() {
        for channel in lock.withLock({ Array(channels.values) }) { channel.close(promise: nil) }
    }
}
