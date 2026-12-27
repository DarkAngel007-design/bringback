import AVFoundation
import Core
import Foundation

/// The phone's voice as a microphone of this Mac, for every app. It needs our driver. See decision 069.
@MainActor
public final class PhoneMicrophone {
    public nonisolated static let uid = "io.github.darkangel007-design.bringback.microphone"
    private static let key = "microphoneBeforePhone"

    /// Whether the driver is there and macOS has loaded it.
    public static var isInstalled: Bool { SoundDevices.find(uid: uid) != nil }

    private struct Failure: Error {}

    private let device: String

    /// `device` is another one only for trying this out without the driver.
    public init(device: String = PhoneMicrophone.uid) { self.device = device }

    /// Plays the voice until it is over. Every app hears the phone meanwhile, and then the microphone from before.
    public func play(_ feed: ScreenFeed) async throws {
        guard let device = SoundDevices.find(uid: device) else { throw Failure() }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        guard let unit = engine.outputNode.audioUnit,
              let format = AVAudioFormat(standardFormatWithSampleRate: Double(Voice.rate), channels: 1)
        else { throw Failure() }
        var wanted = device
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &wanted, size
        ) == noErr else { throw Failure() }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        player.play()
        takeOver(device)
        defer {
            player.stop()
            engine.stop()
            Self.giveBack()
        }
        let waiting = Locked(0)
        while let part = await feed.next() {
            guard part.kind == .sound, let piece = Self.piece(part.data, format) else { continue }
            // More than a fifth of a second would be a voice that comes late. A phone's clock can also run fast.
            let frames = Int(piece.frameLength)
            guard waiting.with({ $0 }) < Voice.rate / 5 else { continue }
            waiting.with { $0 += frames }
            player.scheduleBuffer(piece, completionCallbackType: .dataConsumed) { _ in waiting.with { $0 -= frames } }
        }
    }

    private static func piece(_ data: Data, _ format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0, count <= Voice.rate,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        data.withUnsafeBytes { bytes in
            for index in 0..<count {
                samples[index] = Float(bytes.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)) / 32_768
            }
        }
        return buffer
    }

    private func takeOver(_ device: AudioDeviceID) {
        if let before = SoundDevices.input, before != device {
            UserDefaults.standard.set(SoundDevices.uid(of: before), forKey: Self.key)
        }
        SoundDevices.input = device
    }

    /// Somebody who has chosen another one meanwhile keeps it.
    fileprivate static func giveBack() {
        guard let uid = UserDefaults.standard.string(forKey: key) else { return }
        UserDefaults.standard.removeObject(forKey: key)
        if let ours = SoundDevices.find(uid: Self.uid), SoundDevices.input == ours {
            SoundDevices.input = SoundDevices.find(uid: uid)
        }
    }
}

/// Call when the app starts, in case it ended while the phone was the microphone or the speaker.
@MainActor public func putMacSoundBack() {
    PhoneMicrophone.giveBack()
    OwnSpeaker.giveBackAfterCrash()
}
