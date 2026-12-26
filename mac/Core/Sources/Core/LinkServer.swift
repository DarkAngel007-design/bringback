import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOTLS

/// Accepts connections from the paired device and refuses everyone else.
///
/// For now it answers one request, `GET /v1/hello`, which proves the link works.
public actor LinkServer {
    private let identity: DeviceIdentity
    private let isTrusted: TrustCheck
    private let handshakeLimit: TimeAmount
    private let log: @Sendable (String) -> Void
    private var channel: (any Channel)?

    /// `log` receives short messages about refused connections. They never hold keys or content.
    public init(
        identity: DeviceIdentity,
        handshakeSeconds: Double = 10,
        log: @escaping @Sendable (String) -> Void = { _ in },
        isTrusted: @escaping TrustCheck
    ) {
        self.identity = identity
        self.isTrusted = isTrusted
        self.log = log
        handshakeLimit = .milliseconds(Int64(handshakeSeconds * 1000))
    }

    /// Starts listening and returns the port. Port 0 picks a free one.
    public func start(host: String = "127.0.0.1", port: Int = 0) async throws -> Int {
        guard channel == nil else { throw LinkError.alreadyRunning }
        let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [identity, isTrusted, handshakeLimit, log] channel in
                channel.eventLoop.makeCompletedFuture {
                    let pipeline = channel.pipeline.syncOperations
                    try pipeline.addHandler(LinkTLS.serverHandler(identity: identity, isTrusted: isTrusted))
                    try pipeline.addHandler(HandshakeGuard(limit: handshakeLimit, log: log))
                    try pipeline.configureHTTPServerPipeline(withErrorHandling: true)
                    try pipeline.addHandler(HelloHandler())
                }
            }
            .bind(host: host, port: port)
            .get()
        self.channel = channel
        guard let port = channel.localAddress?.port else { throw LinkError.noPort }
        return port
    }

    public func stop() async throws {
        try await channel?.close()
        channel = nil
    }
}

/// Closes a connection that fails the TLS handshake or never finishes it, so a stranger cannot
/// hold connections open.
private final class HandshakeGuard: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer

    private let limit: TimeAmount
    private let log: @Sendable (String) -> Void
    private var deadline: Scheduled<Void>?

    init(limit: TimeAmount, log: @escaping @Sendable (String) -> Void) {
        self.limit = limit
        self.log = log
    }

    func handlerAdded(context: ChannelHandlerContext) {
        deadline = context.eventLoop.assumeIsolated().scheduleTask(in: limit) { [log] in
            log("Closed a connection that did not finish its handshake in time")
            context.close(promise: nil)
        }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        deadline?.cancel()
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if case TLSUserEvent.handshakeCompleted = event {
            deadline?.cancel()
        }
        context.fireUserInboundEventTriggered(event)
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        log("Refused or lost a connection: \(error)")
        context.close(promise: nil)
    }
}

private final class HelloHandler: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private var isHello = false

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head): isHello = head.method == .GET && head.uri == "/v1/hello"
        case .body: break
        case .end: respond(context: context)
        }
    }

    private func respond(context: ChannelHandlerContext) {
        let body = ByteBuffer(string: isHello ? #"{"v":1}"# : "")
        let headers = HTTPHeaders([
            ("content-type", "application/json"),
            ("content-length", String(body.readableBytes)),
            ("connection", "close")
        ])
        let status: HTTPResponseStatus = isHello ? .ok : .notFound
        context.write(wrapOutboundOut(.head(.init(version: .http1_1, status: status, headers: headers))), promise: nil)
        context.write(wrapOutboundOut(.body(.byteBuffer(body))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil))).assumeIsolated().whenComplete { _ in
            context.close(promise: nil)
        }
    }
}
