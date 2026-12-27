import Foundation
import NIOCore
import NIOHTTP1

/// One request from a connected device.
struct LinkRequest: Sendable {
    let method: String
    let path: String
    let headers: HTTPHeaders
    /// The key the device proved it holds when it connected.
    let device: Fingerprint
    let body: RequestBody
}

struct LinkReply: Sendable {
    let status: Int
    let body: Data
    /// If this is there, the reply goes on for as long as it does, and `body` stays unused.
    let source: (any ScreenSource)?

    init(showing source: any ScreenSource) {
        status = 200
        body = Data()
        self.source = source
    }

    /// Every reply is JSON, even an empty one.
    init(status: Int, json: [String: Any] = [:]) {
        source = nil
        do {
            body = try JSONSerialization.data(withJSONObject: json, options: .sortedKeys)
            self.status = status
        } catch {
            body = Data("{}".utf8)
            self.status = 500
        }
    }
}

typealias RequestHandler = @Sendable (LinkRequest) async -> LinkReply

/// The bytes that follow a request, handed over piece by piece as they arrive.
///
/// Nothing more is read from the network until the last piece has been dealt with, so a file of
/// any size needs only a little memory.
///
/// Unchecked, because only the task answering the request ever touches it.
final class RequestBody: @unchecked Sendable {
    typealias Parts = NIOAsyncChannelInboundStream<HTTPServerRequestPart>.AsyncIterator

    private var parts: Parts
    private let watchdog: Watchdog
    private(set) var isFinished = false

    init(parts: Parts, watchdog: Watchdog) {
        self.parts = parts
        self.watchdog = watchdog
    }

    /// The next piece, or nil at the end. Throws if the connection is lost first.
    func next() async throws -> ByteBuffer? {
        guard !isFinished else { return nil }
        watchdog.arm()
        defer { watchdog.disarm() }
        switch try await parts.next() {
        case .body(let piece): return piece
        case .end:
            isFinished = true
            return nil
        case .head, nil: throw LinkError.closedEarly
        }
    }

    /// The whole body, for short messages. Nil if it is longer than `limit` or never fully arrived.
    func message(upTo limit: Int = 16_384) async -> Data? {
        var data = Data()
        do {
            while let piece = try await next() {
                guard data.count + piece.readableBytes <= limit else { return nil }
                data.append(contentsOf: piece.readableBytesView)
            }
            return data
        } catch {
            return nil
        }
    }
}

/// Closes a connection when the other side stays silent for too long, so nobody can hold it open.
///
/// It runs only while we wait for the other side, never while we are busy ourselves.
final class Watchdog: Sendable {
    private let channel: any Channel
    private let limit: TimeAmount
    private let bark: @Sendable () -> Void
    private let timer: NIOLoopBoundBox<Scheduled<Void>?>

    init(channel: any Channel, limit: TimeAmount, bark: @escaping @Sendable () -> Void) {
        self.channel = channel
        self.limit = limit
        self.bark = bark
        timer = .makeEmptyBox(valueType: Scheduled<Void>.self, eventLoop: channel.eventLoop)
    }

    func arm() {
        channel.eventLoop.execute { [self] in
            timer.value?.cancel()
            timer.value = channel.eventLoop.scheduleTask(in: limit) { [self] in
                bark()
                channel.close(promise: nil)
            }
        }
    }

    func disarm() {
        channel.eventLoop.execute { [self] in
            timer.value?.cancel()
            timer.value = nil
        }
    }
}
