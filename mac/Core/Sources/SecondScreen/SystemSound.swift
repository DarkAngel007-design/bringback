import AppModel
import Core
import CoreMedia
import Foundation
import ScreenCaptureKit

/// Everything this Mac plays, for the phone. The Mac's own speaker is silent meanwhile.
///
/// It needs the permission that showing the screen has already.
public final class SystemSound: NSObject, ScreenSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let request: SoundRequest
    /// At most a fifth of a second waits. If the network is slow, sound is left out, and does not come late.
    private let pieces: AsyncStream<Data?>
    private let add: AsyncStream<Data?>.Continuation
    private var stream: SCStream?
    private var ticking: Task<Void, Never>?
    private let speaker = OwnSpeaker()

    @MainActor public static func open(_ request: SoundRequest) async throws -> SystemSound {
        let sound = SystemSound(request)
        try await sound.start()
        return sound
    }

    private init(_ request: SoundRequest) {
        self.request = request
        (pieces, add) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(10))
    }

    @MainActor private func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw PhoneScreen.Failure(what: "There is no display") }
        let wishes = SCStreamConfiguration()
        wishes.capturesAudio = true
        wishes.excludesCurrentProcessAudio = true
        (wishes.sampleRate, wishes.channelCount) = (request.rate, request.channels)
        // Sound comes only together with a picture, so this asks for the smallest one.
        (wishes.width, wishes.height) = (2, 2)
        wishes.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: wishes, delegate: self)
        let queue = DispatchQueue(label: "system-sound")
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
        speaker.silence()
        // So that the phone knows that we are here while nothing plays.
        ticking = Task { [add] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                add.yield(nil)
            }
        }
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        try? sample.withAudioBufferList { list, _ in
            let channels = list.compactMap { $0.mData?.assumingMemoryBound(to: Float32.self) }
            guard channels.count == request.channels, let first = list.first else { return }
            let count = Int(first.mDataByteSize) / MemoryLayout<Float32>.size
            var samples = [Int16](repeating: 0, count: count * channels.count)
            var isSilent = true
            for (channel, values) in channels.enumerated() {
                for index in 0..<count where values[index] != 0 {
                    isSilent = false
                    samples[index * channels.count + channel] = Int16(max(-1, min(1, values[index])) * 32_767)
                }
            }
            // Every Mac and every phone of ours stores the lower byte first.
            if !isSilent { add.yield(samples.withUnsafeBytes { Data($0) }) }
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: any Error) { add.finish() }

    public func next() async -> ScreenPart? {
        for await piece in pieces {
            return piece.map { ScreenPart(kind: .sound, data: $0) } ?? ScreenPart(kind: .alive)
        }
        return nil
    }

    public func close() async {
        ticking?.cancel()
        add.finish()
        speaker.giveBack()
        try? await stream?.stopCapture()
        stream = nil
    }
}
