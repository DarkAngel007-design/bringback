import NIOCore
import NIOHTTP1

/// Lets us write plain byte buffers where NIO's HTTP encoder expects its own wrapper type.
final class ByteBufferParts<Head: Sendable & Equatable>: ChannelOutboundHandler {
    typealias OutboundIn = HTTPPart<Head, ByteBuffer>
    typealias OutboundOut = HTTPPart<Head, IOData>

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let part: OutboundOut = switch unwrapOutboundIn(data) {
        case .head(let head): .head(head)
        case .body(let bytes): .body(.byteBuffer(bytes))
        case .end(let trailers): .end(trailers)
        }
        context.write(wrapOutboundOut(part), promise: promise)
    }
}
