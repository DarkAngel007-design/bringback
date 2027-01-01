import AppModel
import AudioToolbox
import Core
import Foundation
import os

/// The phone's voice as a microphone of this Mac, for every app. It needs our driver. See decision 069.
@MainActor
public final class PhoneMicrophone {
    public nonisolated static let uid = "io.github.darkangel007-design.bringback.microphone"
    private static let key = "microphoneBeforePhone"

    /// Whether the driver is there and macOS has loaded it.
    public static var isInstalled: Bool { SoundDevices.find(uid: uid) != nil }

    public init() {}

    /// Whether macOS uses it.
    public nonisolated static var isUsed: Bool {
        guard let device = SoundDevices.find(uid: uid) else { return false }
        return SoundDevices.input == device
    }

    /// Plays the voice until it is over. Every app hears the phone meanwhile, until `giveBack`.
    public func play(_ feed: ScreenFeed) async throws {
        guard let device = SoundDevices.find(uid: Self.uid) else { throw VoicePlayer.Failure(what: "no driver") }
        try await playVoice(feed) {
            let player = try VoicePlayer(device: Self.uid)
            // Only once it plays, so that no app hears a microphone without a voice.
            if SoundDevices.input != device { takeOver(device) }
            return MeasuredPlayer(player)
        }
    }

    private func takeOver(_ device: AudioDeviceID) {
        if let before = SoundDevices.input, before != device {
            UserDefaults.standard.set(SoundDevices.uid(of: before), forKey: Self.key)
        }
        SoundDevices.input = device
    }

    /// Somebody who has chosen another one meanwhile keeps it.
    public static func giveBack() {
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

/// Writes down whether the phone sends a voice at all. Only how loud it is, and nothing of what is said.
private final class MeasuredPlayer: VoicePlaying {
    private let player: VoicePlayer
    private var heard = 0
    private var loudest = 0

    init(_ player: VoicePlayer) { self.player = player }

    func play(_ voice: Data) -> VoiceBacklog.Step {
        if heard < Voice.rate * 3 {
            for index in stride(from: 0, to: voice.count - 1, by: 2) {
                let low = UInt16(voice[voice.startIndex + index]), high = UInt16(voice[voice.startIndex + index + 1])
                loudest = max(loudest, Int(Int16(bitPattern: high << 8 | low).magnitude))
            }
            heard += voice.count / 2
            if heard >= Voice.rate * 3 {
                let isUsed = PhoneMicrophone.isUsed
                Logger(subsystem: AppInfo.name, category: "sound").notice(
                    "After 3 seconds: loudest \(self.loudest, privacy: .public), used: \(isUsed, privacy: .public)"
                )
            }
        }
        return player.play(voice)
    }

    func stop() { player.stop() }
}

/// Plays a voice into one device, and stays there.
///
/// Not `AVAudioEngine`: once the Mac's microphone changes, that goes back to the Mac's own speaker and stops. And
/// the microphone always changes here.
public final class VoicePlayer: VoicePlaying {
    public struct Failure: Error {
        public let what: String
    }

    private let queue: AudioQueueRef
    private let backlog = Locked(VoiceBacklog())

    public init(device uid: String) throws {
        let size = MemoryLayout<Int16>.size
        var format = AudioStreamBasicDescription(
            mSampleRate: Double(Voice.rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: UInt32(size),
            mFramesPerPacket: 1, mBytesPerFrame: UInt32(size), mChannelsPerFrame: 1,
            mBitsPerChannel: UInt32(size * 8), mReserved: 0
        )
        var made: AudioQueueRef?
        let calls = DispatchQueue(label: "phone-voice")
        let status = AudioQueueNewOutputWithDispatchQueue(&made, &format, 0, calls) { [backlog] queue, buffer in
            backlog.with { $0.took(Int(buffer.pointee.mAudioDataByteSize) / size) }
            AudioQueueFreeBuffer(queue, buffer)
        }
        guard status == noErr, let made else { throw Failure(what: "no player, \(status)") }
        queue = made
        let place = SoundDevices.tie(made, to: uid)
        let start = place == noErr ? AudioQueueStart(made, nil) : place
        guard start == noErr else {
            AudioQueueDispose(made, true)
            throw Failure(what: "the player did not start, \(start)")
        }
    }

    /// Mono, 24,000 samples per second, two bytes each with the lower one first, as every Mac of ours stores them.
    public func play(_ voice: Data) -> VoiceBacklog.Step {
        let size = MemoryLayout<Int16>.size
        let length = voice.count / size * size
        guard length > 0, length <= Voice.rate * size else { return .skip }
        let step = backlog.with { $0.add(length / size) }
        guard step == .play else { return step }
        var made: AudioQueueBufferRef?
        // What is not taken here still counts as waiting, so a player that refuses everything is found stuck.
        guard AudioQueueAllocateBuffer(queue, UInt32(length), &made) == noErr, let buffer = made else { return .skip }
        voice.withUnsafeBytes { bytes in
            guard let from = bytes.baseAddress else { return }
            buffer.pointee.mAudioData.copyMemory(from: from, byteCount: length)
        }
        buffer.pointee.mAudioDataByteSize = UInt32(length)
        guard AudioQueueEnqueueBuffer(queue, buffer, 0, nil) == noErr else {
            AudioQueueFreeBuffer(queue, buffer)
            return .skip
        }
        return .play
    }

    public func stop() { AudioQueueDispose(queue, true) }
}
