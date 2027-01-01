import AudioToolbox
import Core
import Foundation
import SecondScreen

/// What any app on this Mac hears from our microphone, in slices of a tenth of a second.
final class Listener: Sendable {
    private struct Failure: Error {}

    /// The loudest sample of each slice, from 0 to 32,767.
    private let slices = Locked<[Int]>([])
    nonisolated(unsafe) private let queue: AudioQueueRef

    init() throws {
        let rate = Voice.rate
        var format = AudioStreamBasicDescription(
            mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
            mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        )
        var made: AudioQueueRef?
        let calls = DispatchQueue(label: "listener")
        let status = AudioQueueNewInputWithDispatchQueue(&made, &format, 0, calls) { [slices] queue, buffer, _, _, _ in
            let samples = buffer.pointee.mAudioData.assumingMemoryBound(to: Int16.self)
            let count = Int(buffer.pointee.mAudioDataByteSize) / 2
            let loudest = (0..<count).reduce(0) { max($0, abs(Int(samples[$1]))) }
            slices.with { $0.append(loudest) }
            AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        }
        guard status == noErr, let made else { throw Failure() }
        queue = made
        guard SoundDevices.tie(queue, to: PhoneMicrophone.uid) == noErr else { throw Failure() }
        for _ in 0..<3 {
            var buffer: AudioQueueBufferRef?
            guard AudioQueueAllocateBuffer(queue, UInt32(rate / 10 * 2), &buffer) == noErr, let buffer
            else { throw Failure() }
            AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        }
        guard AudioQueueStart(queue, nil) == noErr else { throw Failure() }
    }

    func stop() -> [Int] {
        AudioQueueDispose(queue, true)
        return slices.with { $0 }
    }
}

/// A tone in the phone's place, for this long.
func toneFeed(seconds: Double) -> ScreenFeed {
    let pieces = Locked(0)
    let start = ContinuousClock.now
    return ScreenFeed {
        let piece = pieces.with { count in defer { count += 1 }; return count }
        guard Double(piece) * 0.02 < seconds else { return nil }
        try await Task.sleep(until: start + .milliseconds(piece * 20), clock: .continuous)
        let frames = Voice.rate / 50
        let samples = (0..<frames).map { index in
            Int16(sin(Double(piece * frames + index) * 2 * .pi * 440 / Double(Voice.rate)) * 8_000)
        }
        return ScreenPart(kind: .sound, data: samples.withUnsafeBytes { Data($0) }).bytes
    }
}

/// The same, but the microphone of this Mac stays as it is.
@MainActor func tryPlayer(seconds: Double) async throws -> [String: Any] {
    guard PhoneMicrophone.isInstalled else { return ["error": "no driver"] }
    let listener = try Listener()
    let player = try VoicePlayer(device: PhoneMicrophone.uid)
    let feed = toneFeed(seconds: seconds)
    var steps: [String: Int] = [:]
    while let part = await feed.next() { steps["\(player.play(part.data))", default: 0] += 1 }
    player.stop()
    return ["heard": listener.stop(), "steps": steps]
}

/// Makes a pretend phone the microphone of this Mac for a moment, and says what an app would hear.
@MainActor func tryMicrophone(seconds: Double) async throws -> [String: Any] {
    guard PhoneMicrophone.isInstalled else { return ["error": "no driver"] }
    let listener = try Listener()
    defer { PhoneMicrophone.giveBack() }
    do { try await PhoneMicrophone().play(toneFeed(seconds: seconds)) } catch {
        return ["error": "\(error)", "heard": listener.stop()]
    }
    return ["heard": listener.stop()]
}
