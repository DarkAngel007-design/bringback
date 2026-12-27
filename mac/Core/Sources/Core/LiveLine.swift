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
    /// Without this, there is only one phone.
    let turns: PhoneTurns?

    func serve() async {
        guard let certificate = try? await stream.channel.nioSSL_peerCertificate().get(),
              let device = Fingerprint(certificate: certificate)
        else { return log("Closed a line without a readable certificate") }
        if let turns, !turns.isActive(device) { return await wait(device, turns) }
        let remote = stream.channel.remoteAddress
        let host = remote?.ipAddress ?? ""
        let line = phone.opened { [channel = stream.channel] in
            channel.close(promise: nil)
        } say: { send($0) }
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

    private func send(_ text: String) {
        let frame = WebSocketFrame(fin: true, opcode: .text, data: ByteBuffer(string: text))
        stream.channel.writeAndFlush(frame, promise: nil)
    }

    /// For a saved phone that is not in use. It hears that it waits, and can say very little.
    private func wait(_ device: Fingerprint, _ turns: PhoneTurns) async {
        let line = turns.opened(by: device, say: send) { [channel = stream.channel] in channel.close(promise: nil) }
        defer { turns.closed(line, by: device) }
        let silence = Watchdog(channel: stream.channel, limit: limits.liveSilence) {}
        do {
            try await stream.executeThenClose { inbound, outbound in
                silence.arm()
                for try await frame in inbound {
                    silence.arm()
                    switch frame.opcode {
                    case .text where frame.fin:
                        guard let message = LiveMessage(json: Data(frame.unmaskedData.readableBytesView)) else {
                            return try await hangUp(.protocolError, to: outbound)
                        }
                        if case .ready = message { send(LiveMessage.turn(isActive: false)) }
                        turns.received(message, from: device)
                        if message == .unpaired { return try await hangUp(.normalClosure, to: outbound) }
                    case .ping:
                        try await outbound.write(WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData))
                    case .pong: break
                    default: return try await hangUp(.normalClosure, to: outbound)
                    }
                }
            }
        } catch {
            log("The line to a waiting phone broke: \(error)")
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
            if counts, turns != nil, case .ready = message { send(LiveMessage.turn(isActive: true)) }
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
