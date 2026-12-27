import Foundation
import NIOCore
import NIOSSL
import NIOWebSocket

/// Listens to the phone on its open line, until either side hangs up.
struct LiveLine: Sendable {
    typealias Stream = NIOAsyncChannel<WebSocketFrame, WebSocketFrame>

    static let path = "/v1/live"

    let stream: Stream
    let limits: LinkServer.Limits
    let log: @Sendable (String) -> Void
    let phone: LivePhone

    func serve() async {
        let remote = stream.channel.remoteAddress
        let host = remote?.ipAddress ?? ""
        let line = phone.opened { [channel = stream.channel] in
            channel.close(promise: nil)
        } say: { [channel = stream.channel] text in
            let frame = WebSocketFrame(fin: true, opcode: .text, data: ByteBuffer(string: text))
            channel.writeAndFlush(frame, promise: nil)
        }
        defer { phone.closed(line) }
        // The phone sends a ping every 20 seconds, so this much silence means that it is gone.
        let silence = Watchdog(channel: stream.channel, limit: limits.liveSilence) { [log] in
            log("The phone went silent")
        }
        do {
            try await stream.executeThenClose { inbound, outbound in
                silence.arm()
                for try await frame in inbound {
                    silence.arm()
                    let source = remote?.port ?? 0
                    let goesOn = try await answer(frame, on: line, from: host, source: source, to: outbound)
                    guard goesOn else { return }
                }
            }
        } catch {
            log("The line to the phone broke: \(error)")
        }
        silence.disarm()
    }

    /// Returns false when the line should end.
    private func answer(
        _ frame: WebSocketFrame, on line: UUID, from host: String, source: Int,
        to outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
    ) async throws -> Bool {
        switch frame.opcode {
        case .text where frame.fin:
            guard let message = LiveMessage(json: Data(frame.unmaskedData.readableBytesView)) else {
                log("The phone said something we do not understand")
                try await hangUp(.protocolError, to: outbound)
                return false
            }
            let counts = phone.received(message, on: line, from: host, source: source)
            guard message == .unpaired else { return counts }
            // The phone waits for this, to be sure that we heard it.
            try await hangUp(.normalClosure, to: outbound)
            return false
        case .ping:
            try await outbound.write(WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData))
            return true
        case .pong:
            return true
        case .connectionClose:
            try await hangUp(.normalClosure, to: outbound)
            return false
        default:
            try await hangUp(.unacceptableData, to: outbound)
            return false
        }
    }

    private func hangUp(
        _ reason: WebSocketErrorCode, to outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
    ) async throws {
        var data = ByteBuffer()
        data.write(webSocketErrorCode: reason)
        try await outbound.write(WebSocketFrame(fin: true, opcode: .connectionClose, data: data))
    }
}
