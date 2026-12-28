import Core
import Foundation
import os

/// How much of the phone's voice still waits to be played, and whether the player takes any of it.
public struct VoiceBacklog: Sendable {
    public enum Step: Equatable, Sendable {
        case play
        /// The voice would come late. A phone's clock can also run fast.
        case skip
        /// The player has taken nothing for a second. It has stopped, and nobody hears the phone.
        case stuck
    }

    /// More than a fifth of a second would be a voice that comes late.
    static let most = Voice.rate / 5

    private var waiting = 0
    /// When the player last took something, or was given something to begin with.
    private var moved = ContinuousClock.now

    public init() {}

    public mutating func add(_ frames: Int, at now: ContinuousClock.Instant = .now) -> Step {
        guard waiting < Self.most else { return now - moved > .seconds(1) ? .stuck : .skip }
        if waiting == 0 { moved = now }
        waiting += frames
        return .play
    }

    public mutating func took(_ frames: Int, at now: ContinuousClock.Instant = .now) {
        waiting = max(0, waiting - frames)
        moved = now
    }
}

/// Plays a voice for the apps on this Mac.
public protocol VoicePlaying {
    func play(_ voice: Data) -> VoiceBacklog.Step
    /// Call once, when it is over.
    func stop()
}

/// Plays all of `feed`. A player that has stopped is replaced, because silence that nobody notices is the worst
/// that can happen here. It throws if there is no new one.
@MainActor
public func playVoice(_ feed: ScreenFeed, with open: @MainActor () throws -> any VoicePlaying) async throws {
    var player: (any VoicePlaying)? = try open()
    defer { player?.stop() }
    while let part = await feed.next() {
        guard part.kind == .sound, player?.play(part.data) == .stuck else { continue }
        Logger(subsystem: AppInfo.name, category: "sound").error("The phone's voice was stuck, so it begins again")
        player?.stop()
        player = nil
        player = try open()
    }
}
