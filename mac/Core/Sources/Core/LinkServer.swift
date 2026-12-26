import Foundation
import NIOCore
import NIOPosix
import NIOSSL

/// Accepts connections from devices that pass `isTrusted`, and refuses everyone else.
public actor LinkServer {
    private let identity: DeviceIdentity
    private let isTrusted: TrustCheck
    private let limits: Limits
    private let log: @Sendable (String) -> Void
    private let handler: RequestHandler
    private var channel: (any Channel)?

    struct Limits: Sendable {
        /// Time to finish the TLS handshake and send the whole request.
        var request: TimeAmount = .seconds(10)
        var bodyBytes = 4096
    }

    /// The main server, for the paired phone. For now it answers one request, `GET /v1/hello`,
    /// which proves the link works.
    ///
    /// `log` receives short messages about refused connections. They never hold keys or content.
    public init(
        identity: DeviceIdentity,
        log: @escaping @Sendable (String) -> Void = { _ in },
        isTrusted: @escaping TrustCheck
    ) {
        self.init(identity: identity, limits: Limits(), log: log, isTrusted: isTrusted) { request in
            request.method == "GET" && request.path == "/v1/hello"
                ? LinkReply(status: 200, json: ["v": 1])
                : LinkReply(status: 404)
        }
    }

    init(
        identity: DeviceIdentity,
        limits: Limits,
        log: @escaping @Sendable (String) -> Void,
        isTrusted: @escaping TrustCheck,
        handler: @escaping RequestHandler
    ) {
        self.identity = identity
        self.limits = limits
        self.log = log
        self.isTrusted = isTrusted
        self.handler = handler
    }

    /// Starts listening and returns the port. Port 0 picks a free one.
    public func start(host: String = "127.0.0.1", port: Int = 0) async throws -> Int {
        guard channel == nil else { throw LinkError.alreadyRunning }
        let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [identity, isTrusted, limits, log, handler] channel in
                channel.eventLoop.makeCompletedFuture {
                    let pipeline = channel.pipeline.syncOperations
                    try pipeline.addHandler(LinkTLS.serverHandler(identity: identity, isTrusted: isTrusted))
                    try pipeline.configureHTTPServerPipeline(withErrorHandling: true)
                    try pipeline.addHandler(RequestReader(limits: limits, log: log, handler: handler))
                }
            }
            .bind(host: host, port: port)
            .get()
        self.channel = channel
        guard let port = channel.localAddress?.port else { throw LinkError.noPort }
        return port
    }

    /// Stops accepting connections. Requests already being answered can finish.
    public func stop() async throws {
        try await channel?.close()
        channel = nil
    }
}
