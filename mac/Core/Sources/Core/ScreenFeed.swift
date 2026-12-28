import Foundation
import NIOCore

/// One piece of a screen or of sound as it arrives. See "The phone's screen" in `protocol/README.md`.
public struct ScreenPart: Equatable, Sendable {
    public enum Kind: UInt8, Sendable {
        /// Nothing has changed, and the phone is still here.
        case alive
        /// The H.264 settings for the pictures that follow.
        case setup
        /// A picture that needs no other one.
        case key
        /// A picture that builds on the one before.
        case picture
        /// Samples, see "Sound" in `protocol/README.md`.
        case sound
    }

    public let kind: Kind
    public let data: Data

    public init(kind: Kind, data: Data = Data()) {
        self.kind = kind
        self.data = data
    }

    /// As it travels.
    package var bytes: ByteBuffer {
        var bytes = ByteBuffer()
        bytes.writeInteger(kind.rawValue)
        bytes.writeInteger(UInt32(data.count))
        bytes.writeBytes(data)
        return bytes
    }
}

/// Finds the parts in the stream of bytes. Refuses anything that no phone of ours would send.
struct ScreenParts {
    struct Nonsense: Error {}

    /// A phone's whole screen as one picture stays far below this.
    static let longest = 4_194_304
    private var waiting = ByteBuffer()

    mutating func add(_ piece: ByteBuffer) {
        var piece = piece
        waiting.discardReadBytes()
        waiting.writeBuffer(&piece)
    }

    /// Nil if the next part has not fully arrived.
    mutating func next() throws -> ScreenPart? {
        let start = waiting.readerIndex
        guard let kind = waiting.getInteger(at: start, as: UInt8.self),
              let length = waiting.getInteger(at: start + 1, as: UInt32.self)
        else { return nil }
        guard let kind = ScreenPart.Kind(rawValue: kind), length <= Self.longest, (kind == .alive) == (length == 0)
        else { throw Nonsense() }
        guard let bytes = waiting.getBytes(at: start + 5, length: Int(length)) else { return nil }
        waiting.moveReaderIndex(forwardBy: 5 + Int(length))
        return ScreenPart(kind: kind, data: Data(bytes))
    }
}

/// The phone's screen on its way in. It ends when the phone stops, or when nobody asks for more.
///
/// Unchecked, because only the task that shows it ever touches it.
public final class ScreenFeed: @unchecked Sendable {
    private let more: () async throws -> ByteBuffer?
    private var parts = ScreenParts()

    package init(more: @escaping () async throws -> ByteBuffer?) {
        self.more = more
    }

    /// The same, but it also ends once `goesOn` says no.
    public init(from other: ScreenFeed, while goesOn: @escaping @Sendable () async -> Bool) {
        parts = other.parts
        more = { await goesOn() ? try await other.more() : nil }
    }

    /// The next part, or nil when it is over, for whatever reason.
    public func next() async -> ScreenPart? {
        do {
            while true {
                if let part = try parts.next() { return part }
                guard let piece = try await more() else { return nil }
                parts.add(piece)
            }
        } catch {
            return nil
        }
    }
}
