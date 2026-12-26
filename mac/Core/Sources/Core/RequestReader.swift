import Foundation
import NIOCore
import NIOHTTP1
import NIOSSL

/// Reads one request from a connection, passes it on, writes the reply and hangs up.
///
/// A connection that is too slow or sends too much is closed, so a stranger cannot hold
/// connections open or fill memory.
final class RequestReader: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let limits: LinkServer.Limits
    private let log: @Sendable (String) -> Void
    private let handler: RequestHandler
    private var head: HTTPRequestHead?
    private var body = ByteBuffer()
    private var deadline: Scheduled<Void>?
    private var answer: Task<Void, Never>?

    init(limits: LinkServer.Limits, log: @escaping @Sendable (String) -> Void, handler: @escaping RequestHandler) {
        self.limits = limits
        self.log = log
        self.handler = handler
    }

    func handlerAdded(context: ChannelHandlerContext) {
        deadline = context.eventLoop.assumeIsolated().scheduleTask(in: limits.request) { [log] in
            log("Closed a connection that took too long to connect or ask")
            context.close(promise: nil)
        }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        deadline?.cancel()
        answer?.cancel()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard answer == nil else { return }
        switch unwrapInboundIn(data) {
        case .head(let head):
            self.head = head
        case .body(var part):
            guard body.readableBytes + part.readableBytes <= limits.bodyBytes else {
                log("Closed a connection that sent too much")
                return context.close(promise: nil)
            }
            body.writeBuffer(&part)
        case .end:
            deadline?.cancel()
            reply(context: context)
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        log("Refused or lost a connection: \(error)")
        context.close(promise: nil)
    }

    private func reply(context: ChannelHandlerContext) {
        // TLS has already checked this certificate. Reading it again says which device it is.
        guard let head,
              let certificate = try? context.pipeline.syncOperations.nioSSL_peerCertificate(),
              let device = Fingerprint(certificate: certificate)
        else {
            log("Closed a connection without a readable certificate")
            return context.close(promise: nil)
        }
        let request = LinkRequest(
            method: head.method.rawValue, path: head.uri, body: Data(body.readableBytesView), device: device
        )
        let loop = context.eventLoop
        let bound = NIOLoopBound((self, context), eventLoop: loop)
        answer = Task { [handler] in
            let reply = await handler(request)
            loop.execute {
                let (reader, context) = bound.value
                reader.write(reply, context: context)
            }
        }
    }

    private func write(_ reply: LinkReply, context: ChannelHandlerContext) {
        guard context.channel.isActive else { return }
        let headers = HTTPHeaders([
            ("content-type", "application/json"),
            ("content-length", String(reply.body.count)),
            ("connection", "close")
        ])
        let head = HTTPResponseHead(version: .http1_1, status: .init(statusCode: reply.status), headers: headers)
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: reply.body)))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil))).assumeIsolated().whenComplete { _ in
            context.close(promise: nil)
        }
    }
}
