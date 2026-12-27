import CoreMedia
import Foundation
import NIOCore
import Testing
import VideoToolbox
@testable import AppModel
@testable import Core

/// For what only one task at a time touches, although the compiler cannot see it.
private final class Box<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct ScreenModelTests {
    private let live = LivePhone()
    private let said = Locked<[String]>([])

    private func connect() {
        let line = live.opened {} say: { [said] text in said.with { $0.append(text) } }
        _ = live.received(.ready(port: 1), on: line, from: "10.0.0.2")
    }

    /// Sends what is put in, and ends with `finish`.
    private func feed() -> (ScreenFeed, AsyncStream<ByteBuffer>.Continuation) {
        let (pieces, send) = AsyncStream<ByteBuffer>.makeStream()
        let iterator = Box(pieces.makeAsyncIterator())
        return (ScreenFeed { await iterator.value.next() }, send)
    }

    @Test func nothingIsShownWithoutAsking() async {
        connect()
        let model = ScreenModel(live: live)
        let (feed, _) = feed()
        #expect(await !model.show(feed))
        #expect(model.state == .off)
    }

    @Test func showsItUntilThePhoneStops() async throws {
        let model = ScreenModel(live: live)
        model.ask()
        #expect(model.state == .off, "there is no phone to ask")
        connect()
        var drawn: [ScreenPart.Kind] = []
        var ends = 0
        model.onPart = { drawn.append($0.kind) }
        model.onEnd = { ends += 1 }
        model.ask()
        #expect(model.state == .asking && said.with { $0.last?.contains("\"wanted\":true") == true })
        let (feed, send) = feed()
        send.yield(ByteBuffer(bytes: [1, 0, 0, 0, 1, 9, 0, 0, 0, 0, 0, 2, 0, 0, 0, 1, 9]))
        send.finish()
        #expect(await model.show(feed))
        #expect(drawn == [.setup, .key] && ends == 1 && model.state == .off)
    }

    @Test func closingTheWindowTellsThePhone() async throws {
        connect()
        let model = ScreenModel(live: live)
        model.ask()
        let (feed, send) = feed()
        let showing = Task { await model.show(feed) }
        while model.state != .showing { await Task.yield() }
        model.close()
        #expect(model.state == .off && said.with { $0.last?.contains("\"wanted\":false") == true })
        send.yield(ByteBuffer(bytes: [0, 0, 0, 0, 0]))
        #expect(await showing.value)
    }

    @Test func givesUpWhenNobodyAnswers() async throws {
        connect()
        let model = ScreenModel(live: live, patience: .milliseconds(20))
        model.ask()
        while model.state != .off { try await Task.sleep(for: .milliseconds(5)) }
        #expect(said.with { $0.last?.contains("\"wanted\":false") == true })
    }

    /// macOS makes a picture, we write it the way Android does, and macOS has to be able to read it again.
    @Test func picturesInAndroidsFormCanBeDrawn() async throws {
        let original = try Self.encoded(width: 320, height: 640)
        let format = try #require(original.formatDescription)
        let sets = try (0..<2).map { index in
            var start: UnsafePointer<UInt8>?
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: index, parameterSetPointerOut: &start, parameterSetSizeOut: &count,
                parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
            )
            return Data(bytes: try #require(start), count: count)
        }
        let code = Data([0, 0, 0, 1])
        var android = Data()
        var rest = try #require(original.dataBuffer).dataBytes()
        while rest.count > 4 {
            let length = rest.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            android += code + rest.dropFirst(4).prefix(length)
            rest = Data(rest.dropFirst(4 + length))
        }
        var pictures = ScreenPictures()
        let setup = pictures.sample(for: ScreenPart(kind: .setup, data: code + sets[0] + code + sets[1]))
        #expect(setup == nil)
        #expect(pictures.size == CGSize(width: 320, height: 640))
        let early = pictures.sample(for: ScreenPart(kind: .picture, data: android))
        #expect(early == nil, "there is nothing to build on yet")
        let drawn = pictures.sample(for: ScreenPart(kind: .key, data: android))
        let sample = try #require(drawn)
        var session: VTDecompressionSession?
        VTDecompressionSessionCreate(
            allocator: nil, formatDescription: try #require(sample.formatDescription), decoderSpecification: nil,
            imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &session
        )
        let height = Locked(0)
        let status = VTDecompressionSessionDecodeFrame(
            try #require(session), sampleBuffer: sample, flags: [], infoFlagsOut: nil
        ) { _, _, image, _, _ in height.with { $0 = image.map(CVPixelBufferGetHeight) ?? -1 } }
        #expect(status == noErr && height.with { $0 } == 640)
    }

    private static func encoded(width: Int32, height: Int32) throws -> CMSampleBuffer {
        var session: VTCompressionSession?
        VTCompressionSessionCreate(
            allocator: nil, width: width, height: height, codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &session
        )
        var image: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(width), Int(height), kCVPixelFormatType_32BGRA, nil, &image)
        let result = Box<CMSampleBuffer?>(nil)
        let encoder = try #require(session)
        VTCompressionSessionEncodeFrame(
            encoder, imageBuffer: try #require(image), presentationTimeStamp: .zero, duration: .invalid,
            frameProperties: nil, infoFlagsOut: nil
        ) { _, _, sample in result.value = sample }
        VTCompressionSessionCompleteFrames(encoder, untilPresentationTimeStamp: .invalid)
        return try #require(result.value)
    }
}
