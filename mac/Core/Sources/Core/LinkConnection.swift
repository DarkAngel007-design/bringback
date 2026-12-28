import Foundation
import NIOCore
import NIOHTTP1
import NIOSSL

/// Answers the one request a device sends on a connection, then hangs up.
struct LinkConnection: Sendable {
    typealias Stream = NIOAsyncChannel<HTTPServerRequestPart, HTTPPart<HTTPResponseHead, ByteBuffer>>

    let stream: Stream
    let limits: LinkServer.Limits
    let log: @Sendable (String) -> Void
    let handler: RequestHandler

    /// `connecting` has been watching since the device connected.
    func serve(connecting: Watchdog) async {
        do {
            try await stream.executeThenClose { inbound, outbound in
                var parts = inbound.makeAsyncIterator()
                let first = try await parts.next()
                connecting.disarm()
                guard case .head(let head) = first else { return }
                // TLS has already checked this certificate. Reading it again says which device it is.
                guard let certificate = try await stream.channel.nioSSL_peerCertificate().get(),
                      let device = Fingerprint(certificate: certificate)
                else { return log("Closed a connection without a readable certificate") }

                let silence = Watchdog(channel: stream.channel, limit: limits.silence) { [log] in
                    log("Closed a connection that went silent")
                }
                let body = RequestBody(parts: parts, watchdog: silence)
                let request = LinkRequest(
                    method: head.method.rawValue, path: head.uri, headers: head.headers, device: device, body: body
                )
                let reply = await handler(request)
                if let source = reply.source {
                    // Closed in any case, also when the phone is gone.
                    do {
                        try await show(source, to: outbound, silence: silence)
                    } catch {
                        log("The display ended: \(error)")
                    }
                    await source.close()
                    return
                }
                try await write(reply, to: outbound)
                if !body.isFinished { try await hangUpGently(body) }
            }
        } catch {
            log("Refused or lost a connection: \(error)")
        }
        connecting.disarm()
    }

    private func write(
        _ reply: LinkReply, to outbound: NIOAsyncChannelOutboundWriter<HTTPPart<HTTPResponseHead, ByteBuffer>>
    ) async throws {
        let headers = HTTPHeaders([
            ("content-type", "application/json"),
            ("content-length", String(reply.body.count)),
            ("connection", "close")
        ])
        let head = HTTPResponseHead(version: .http1_1, status: .init(statusCode: reply.status), headers: headers)
        try await outbound.write(.head(head))
        try await outbound.write(.body(ByteBuffer(bytes: reply.body)))
        try await outbound.write(.end(nil))
    }

    private func show(
        _ source: any ScreenSource,
        to outbound: NIOAsyncChannelOutboundWriter<HTTPPart<HTTPResponseHead, ByteBuffer>>, silence: Watchdog
    ) async throws {
        let headers = HTTPHeaders([
            ("content-type", "application/octet-stream"), ("transfer-encoding", "chunked"), ("connection", "close"),
            ("displays", String(source.displays))
        ])
        try await outbound.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: headers)))
        while let part = await source.next() {
            // If nothing gets through for so long, the phone is gone.
            silence.arm()
            try await outbound.write(.body(part.bytes))
            silence.disarm()
        }
        try await outbound.write(.end(nil))
    }

    /// We answered before the whole body arrived. Closing at once could make the other side lose
    /// the answer, so give it a moment to read it and hang up first.
    private func hangUpGently(_ body: RequestBody) async throws {
        let patience = Watchdog(channel: stream.channel, limit: .seconds(2)) {}
        patience.arm()
        defer { patience.disarm() }
        while try await body.next() != nil {}
    }
}
