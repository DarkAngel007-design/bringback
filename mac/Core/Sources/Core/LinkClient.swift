import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL

public enum LinkError: Error, Equatable {
    case alreadyRunning
    case noPort
    /// The other device closed the connection before it answered. It may not know our key.
    case closedEarly
    case responseTooLarge
}

public struct LinkResponse: Sendable, Equatable {
    public let status: Int
    public let body: String
}

/// Opens connections to the paired device, and only to that device.
public struct LinkClient: Sendable {
    private let identity: DeviceIdentity

    public init(identity: DeviceIdentity) {
        self.identity = identity
    }

    /// Sends one GET request. It fails before sending anything if the other side's key is not `expecting`.
    public func get(_ path: String, host: String, port: Int, expecting: Fingerprint) async throws -> LinkResponse {
        let request = OutgoingRequest(method: .GET, path: path, host: host)
        return try await send(request, port: port, expecting: expecting)
    }

    func send(_ request: OutgoingRequest, port: Int, expecting: Fingerprint) async throws -> LinkResponse {
        let response = MultiThreadedEventLoopGroup.singleton.any().makePromise(of: LinkResponse.self)
        do {
            let channel = try await ClientBootstrap(group: response.futureResult.eventLoop)
                .connectTimeout(.seconds(10))
                .channelInitializer { [identity] channel in
                    channel.eventLoop.makeCompletedFuture {
                        let pipeline = channel.pipeline.syncOperations
                        try pipeline.addHandler(LinkTLS.clientHandler(identity: identity, expecting: expecting))
                        try pipeline.addHTTPClientHandlers()
                        try pipeline.addHandler(IdleStateHandler(allTimeout: .seconds(10)))
                        try pipeline.addHandler(RequestSender(request: request, response: response))
                    }
                }
                .connect(host: request.host, port: port)
                .get()
            defer { channel.close(promise: nil) }
            return try await response.futureResult.get()
        } catch {
            // If the connection never opened, no handler will complete the promise.
            response.fail(error)
            throw error
        }
    }
}

struct OutgoingRequest: Sendable {
    var method: HTTPMethod
    var path: String
    var host: String
    var body = Data()
}

private final class RequestSender: ChannelInboundHandler {
    typealias InboundIn = HTTPClientResponsePart
    typealias OutboundOut = HTTPClientRequestPart

    private static let maxBody = 1_048_576
    private let request: OutgoingRequest
    private let response: EventLoopPromise<LinkResponse>
    private var status = 0
    private var body = ByteBuffer()

    init(request: OutgoingRequest, response: EventLoopPromise<LinkResponse>) {
        self.request = request
        self.response = response
    }

    // The TLS handler queues this and sends it only after the other side's key has been checked.
    func channelActive(context: ChannelHandlerContext) {
        let headers: HTTPHeaders = ["host": request.host, "content-length": String(request.body.count)]
        let head = HTTPRequestHead(version: .http1_1, method: request.method, uri: request.path, headers: headers)
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: request.body)))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head):
            status = Int(head.status.code)
        case .body(var part):
            guard body.readableBytes + part.readableBytes <= Self.maxBody else {
                return fail(context, LinkError.responseTooLarge)
            }
            body.writeBuffer(&part)
        case .end:
            response.succeed(LinkResponse(status: status, body: String(buffer: body)))
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is IdleStateHandler.IdleStateEvent {
            fail(context, ChannelError.connectTimeout(.seconds(10)))
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        fail(context, error)
    }

    func channelInactive(context: ChannelHandlerContext) {
        response.fail(LinkError.closedEarly)
    }

    private func fail(_ context: ChannelHandlerContext, _ error: any Error) {
        response.fail(error)
        context.close(promise: nil)
    }
}
