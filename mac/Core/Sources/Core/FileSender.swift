import Crypto
import Foundation
import NIOCore
import UniformTypeIdentifiers

public enum TransferError: Error, Equatable {
    /// Folders cannot be sent yet.
    case isFolder
    case unreadable
    /// The file was edited while it was being sent.
    case fileChanged
    /// The other device said no. Both texts can be shown to the person.
    case refused(message: String, nextStep: String)
    /// The other device stayed out of reach. Sending the same `PreparedFile` again continues where it stopped.
    case unreachable
}

/// A file that has been read once and is ready to send.
///
/// Keep it between tries. It carries the ID that lets the other device continue a file it already
/// has part of.
public struct PreparedFile: Sendable {
    public let url: URL
    public var name: String { offer.name }
    public var size: Int64 { offer.size }
    let offer: FileOffer

    /// Reads the whole file, to work out the hash that lets the other side check it.
    public init(_ url: URL) async throws {
        self.url = url
        offer = try await FileSender.describe(url)
    }
}

/// Sends files to the paired phone, of any type and any size.
public struct FileSender: Sendable {
    public struct Progress: Equatable, Sendable {
        public let sent: Int64
        public let total: Int64
    }

    private let client: LinkClient
    private let host: String
    private let port: Int
    private let expecting: Fingerprint
    /// Waits between tries. It gives up after the last one, unless bytes got through in between.
    private let pauses: [Duration]

    public init(identity: DeviceIdentity, host: String, port: Int, expecting: Fingerprint) {
        self.init(
            identity: identity, host: host, port: port, expecting: expecting,
            pauses: [.milliseconds(250), .seconds(1), .seconds(2), .seconds(4), .seconds(8)]
        )
    }

    init(identity: DeviceIdentity, host: String, port: Int, expecting: Fingerprint, pauses: [Duration]) {
        client = LinkClient(identity: identity)
        self.host = host
        self.port = port
        self.expecting = expecting
        self.pauses = pauses
    }

    /// Sends one file and returns when the other device has checked and saved it.
    public func send(_ file: URL, progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws {
        try await send(PreparedFile(file), progress: progress)
    }

    /// The same, for a file that is already prepared. Use this to try again later.
    public func send(_ file: PreparedFile, progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws {
        let offer = file.offer
        var failures = 0
        var damaged = 0
        var furthest: Int64 = -1
        while true {
            do {
                switch try await deliver(offer, file: file.url, progress: progress) {
                case .done: return
                case .refused(let message, let nextStep):
                    throw TransferError.refused(message: message, nextStep: nextStep)
                case .send(from: 0):
                    // Everything arrived, but the hash is wrong. The usual cause is an edit while sending.
                    damaged += 1
                    if damaged == 2 { throw TransferError.fileChanged }
                    continue
                case .send: break
                }
            } catch let error as TransferError {
                throw error
            } catch let interruption as Interruption {
                if interruption.reached > furthest { failures = 0 }
                furthest = max(furthest, interruption.reached)
            }
            guard failures < pauses.count else { throw TransferError.unreachable }
            try await Task.sleep(for: pauses[failures])
            failures += 1
        }
    }

    /// Tells the other device to throw away what it has of a file that was cancelled. If it is out of reach or
    /// older than this, it does so by itself after some days.
    public func forget(_ file: PreparedFile) async {
        let request = OutgoingRequest(
            method: .DELETE, path: "/v1/files/\(file.offer.fileID)", host: host, patience: .seconds(5)
        )
        _ = try? await client.send(request, port: port, expecting: expecting)
    }

    /// The connection was lost. `reached` is how much the other side had when this try began.
    private struct Interruption: Error { let reached: Int64 }

    /// One try: offer the file, then send whatever the other side is missing.
    private func deliver(
        _ offer: FileOffer, file: URL, progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> FileReply {
        // Patient, because after a restart the other side first reads back what it already has.
        var ask = OutgoingRequest(method: .POST, path: "/v1/files", host: host, patience: .minutes(10))
        ask.body = .data(try offer.message())
        let answer = try await reply(to: ask, reached: -1)
        guard case .send(let offset) = answer else { return answer }
        guard offset <= offer.size else { throw TransferError.unreadable }
        let slice = try FileSlice(file: file, from: offset, size: offer.size, progress: progress)
        let send = OutgoingRequest(
            method: .PUT, path: "/v1/files/\(offer.fileID)", host: host,
            headers: ["upload-offset": String(offset)], body: .file(slice), patience: .seconds(60)
        )
        return try await reply(to: send, reached: offset)
    }

    private func reply(to request: OutgoingRequest, reached: Int64) async throws -> FileReply {
        do {
            let response = try await client.send(request, port: port, expecting: expecting)
            guard let reply = FileReply(json: response.body) else { throw LinkError.closedEarly }
            return reply
        } catch let error as TransferError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Interruption(reached: reached)
        }
    }

    static func describe(_ file: URL) async throws -> FileOffer {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) else {
            throw TransferError.unreadable
        }
        guard !isFolder.boolValue else { throw TransferError.isFolder }
        guard let handle = try? FileHandle(forReadingFrom: file) else { throw TransferError.unreadable }
        defer { try? handle.close() }
        var hash = SHA256()
        var size: Int64 = 0
        while let piece = try handle.readPiece(upTo: 1_048_576) {
            try Task.checkCancellation()
            hash.update(data: piece)
            size += Int64(piece.count)
        }
        return FileOffer(
            name: safeName(file.lastPathComponent),
            size: size,
            sha256: hash.finalize().map { String(format: "%02x", $0) }.joined(),
            mimeType: UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        )
    }

    /// A Mac file name can hold characters that the protocol refuses.
    static func safeName(_ name: String) -> String {
        let safe = String(String.UnicodeScalarView(name.unicodeScalars.map { scalar in
            scalar == "/" || scalar == "\\" || scalar.value < 0x20 || scalar.value == 0x7F ? "_" : scalar
        }))
        return safe.isEmpty ? "file" : safe
    }
}

/// Part of a file on disk, read piece by piece while it is sent.
///
/// Unchecked, because only the task sending it ever touches it.
final class FileSlice: @unchecked Sendable {
    let count: Int64
    private let handle: FileHandle
    private let size: Int64
    private let progress: @Sendable (FileSender.Progress) -> Void
    private var position: Int64

    init(
        file: URL, from offset: Int64, size: Int64, progress: @escaping @Sendable (FileSender.Progress) -> Void
    ) throws {
        guard let handle = try? FileHandle(forReadingFrom: file) else { throw TransferError.unreadable }
        try handle.seek(toOffset: UInt64(offset))
        self.handle = handle
        self.size = size
        self.progress = progress
        position = offset
        count = size - offset
    }

    deinit { try? handle.close() }

    func next() throws -> ByteBuffer? {
        guard position < size else { return nil }
        let wanted = Int(min(262_144, size - position))
        // Shorter than when we hashed it, so it was changed.
        guard let piece = try handle.readPiece(upTo: wanted) else { throw TransferError.fileChanged }
        position += Int64(piece.count)
        progress(.init(sent: position, total: size))
        return ByteBuffer(bytes: piece)
    }
}

extension FileHandle {
    /// The next piece of the file, or nil at the end.
    ///
    /// `read` leaves each piece in memory until the surrounding work pauses, which for a large file
    /// means keeping most of it. The pool lets go of each piece as soon as we are done with it.
    func readPiece(upTo count: Int) throws -> Data? {
        try autoreleasepool {
            guard let piece = try read(upToCount: count), !piece.isEmpty else { return nil }
            return piece
        }
    }
}
