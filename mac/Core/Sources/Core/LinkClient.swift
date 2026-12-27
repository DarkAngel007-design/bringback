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
    /// The other device understood us, or an older version of it did not, and said no.
    case refused
}

public struct LinkResponse: Sendable, Equatable {
    public let status: Int
    public let body: String
}

struct OutgoingRequest: Sendable {
    enum Body: Sendable {
        case data(Data)
        case file(FileSlice)

        var count: Int64 {
            switch self {
            case .data(let data): Int64(data.count)
            case .file(let slice): slice.count
            }
        }
    }

    var method: HTTPMethod
    var path: String
    var host: String
    var headers: HTTPHeaders = [:]
    var body = Body.data(Data())
    /// How long the other side may stay silent.
    var patience: TimeAmount = .seconds(30)
}

/// Opens connections to the paired device, and only to that device.
public struct LinkClient: Sendable {
    private typealias Stream = NIOAsyncChannel<HTTPClientResponsePart, HTTPPart<HTTPRequestHead, ByteBuffer>>

    private let identity: DeviceIdentity

    public init(identity: DeviceIdentity) {
        self.identity = identity
    }

    /// Sends one GET request. It fails before sending anything if the other side's key is not `expecting`.
    public func get(_ path: String, host: String, port: Int, expecting: Fingerprint) async throws -> LinkResponse {
        let request = OutgoingRequest(method: .GET, path: path, host: host)
        return try await send(request, port: port, expecting: expecting)
    }

    /// Tells a phone that it is not paired any more. It checks that this comes from its own Mac.
    public func unpair(at place: PhoneAddress, expecting: Fingerprint) async throws {
        let message: [String: Any] = [
            "v": 1, "type": "pair.end", "id": "msg_" + UUID().uuidString.lowercased(), "body": [String: Any]()
        ]
        var request = OutgoingRequest(method: .POST, path: "/v1/unpair", host: place.host, patience: .seconds(5))
        request.body = .data(try JSONSerialization.data(withJSONObject: message))
        _ = try await send(request, port: place.port, expecting: expecting)
    }

    /// Puts text into the phone's clipboard.
    public func send(_ text: SentText, to place: PhoneAddress, expecting: Fingerprint) async throws {
        var request = OutgoingRequest(method: .POST, path: "/v1/text", host: place.host, patience: .seconds(8))
        request.body = .data(try text.message())
        let answer = try await send(request, port: place.port, expecting: expecting)
        guard answer.status == 200 else { throw LinkError.refused }
    }

    /// Hands over the message of a `GuardAlert`. It throws unless the phone has saved it.
    public func send(alert message: Data, to place: PhoneAddress, expecting: Fingerprint) async throws {
        var request = OutgoingRequest(method: .POST, path: "/v1/guard", host: place.host, patience: .seconds(20))
        request.body = .data(message)
        let answer = try await send(request, port: place.port, expecting: expecting)
        guard answer.status == 200 else { throw LinkError.refused }
    }

    func send(_ request: OutgoingRequest, port: Int, expecting: Fingerprint) async throws -> LinkResponse {
        let stream = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connectTimeout(.seconds(10))
            .connect(host: request.host, port: port) { [identity] channel in
                channel.eventLoop.makeCompletedFuture {
                    let pipeline = channel.pipeline.syncOperations
                    try pipeline.addHandler(LinkTLS.clientHandler(identity: identity, expecting: expecting))
                    try pipeline.addHTTPClientHandlers()
                    try pipeline.addHandler(ByteBufferParts<HTTPRequestHead>())
                    try pipeline.addHandler(IdleStateHandler(allTimeout: request.patience))
                    try pipeline.addHandler(CloseWhenIdle())
                    return try Stream(wrappingChannelSynchronously: channel)
                }
            }
        return try await stream.executeThenClose { inbound, outbound in
            try await withThrowingTaskGroup(of: LinkResponse?.self) { group in
                // The other side may answer before it has everything, for example when its disk is
                // full, so read the answer while still sending.
                group.addTask {
                    try await Self.write(request, to: outbound, channel: stream.channel)
                    return nil
                }
                group.addTask { try await Self.readResponse(from: inbound) }
                defer { group.cancelAll() }
                while let finished = try await group.next() {
                    if let response = finished { return response }
                }
                throw LinkError.closedEarly
            }
        }
    }

    // The TLS handler sends nothing until the other side's key has been checked.
    private static func write(
        _ request: OutgoingRequest,
        to outbound: NIOAsyncChannelOutboundWriter<HTTPPart<HTTPRequestHead, ByteBuffer>>,
        channel: any Channel
    ) async throws {
        var headers = request.headers
        headers.replaceOrAdd(name: "host", value: request.host)
        headers.replaceOrAdd(name: "content-length", value: String(request.body.count))
        let head = HTTPRequestHead(version: .http1_1, method: request.method, uri: request.path, headers: headers)
        do {
            try await outbound.write(.head(head))
            switch request.body {
            case .data(let data):
                try await outbound.write(.body(ByteBuffer(bytes: data)))
            case .file(let slice):
                // Wait until each piece has gone out before reading the next. `outbound.write` can
                // return earlier than that, and on a slow network the file would then pile up in memory.
                while let piece = try slice.next() {
                    try Task.checkCancellation()
                    try await channel.writeAndFlush(HTTPPart<HTTPRequestHead, ByteBuffer>.body(piece)).get()
                }
            }
            try await outbound.write(.end(nil))
        } catch let error as TransferError {
            throw error
        } catch {
            // The connection is gone. Reading the answer reports that, or finds that the other
            // side answered first and then hung up.
        }
    }

    private static func readResponse(
        from inbound: NIOAsyncChannelInboundStream<HTTPClientResponsePart>
    ) async throws -> LinkResponse {
        var status = 0
        var body = ByteBuffer()
        for try await part in inbound {
            switch part {
            case .head(let head): status = Int(head.status.code)
            case .body(var piece):
                guard body.readableBytes + piece.readableBytes <= 1_048_576 else { throw LinkError.responseTooLarge }
                body.writeBuffer(&piece)
            case .end: return LinkResponse(status: status, body: String(buffer: body))
            }
        }
        throw LinkError.closedEarly
    }
}

private final class CloseWhenIdle: ChannelInboundHandler {
    typealias InboundIn = NIOAny

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is IdleStateHandler.IdleStateEvent {
            context.close(promise: nil)
        } else {
            context.fireUserInboundEventTriggered(event)
        }
    }
}
