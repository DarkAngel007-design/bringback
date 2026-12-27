import Foundation
import NIOCore
import Testing
@testable import Core

@Suite struct ScreenFeedTests {
    private func bytes(_ kind: UInt8, _ content: [UInt8]) -> [UInt8] {
        [kind] + withUnsafeBytes(of: UInt32(content.count).bigEndian, Array.init) + content
    }

    @Test(arguments: [1, 3, 7, 1000]) func findsThePartsHoweverTheyArePieced(_ size: Int) async {
        let all = bytes(1, [7, 8]) + bytes(0, []) + bytes(2, Array(repeating: 5, count: 40)) + bytes(3, [6])
        var pieces = stride(from: 0, to: all.count, by: size).map {
            ByteBuffer(bytes: all[$0..<min($0 + size, all.count)])
        }
        let feed = ScreenFeed { pieces.isEmpty ? nil : pieces.removeFirst() }
        var parts: [ScreenPart] = []
        while let part = await feed.next() { parts.append(part) }
        #expect(parts == [
            ScreenPart(kind: .setup, data: Data([7, 8])), ScreenPart(kind: .alive),
            ScreenPart(kind: .key, data: Data(repeating: 5, count: 40)), ScreenPart(kind: .picture, data: Data([6]))
        ])
    }

    @Test(arguments: [
        [9, 0, 0, 0, 1, 1], [2, 0, 0, 0, 0], [0, 0, 0, 0, 1, 1], [2, 255, 255, 255, 255, 1]
    ] as [[UInt8]]) func stopsAtNonsense(_ bytes: [UInt8]) {
        var parts = ScreenParts()
        parts.add(ByteBuffer(bytes: bytes))
        #expect(throws: ScreenParts.Nonsense.self) { try parts.next() }
    }
}
