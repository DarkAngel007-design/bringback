import Core
import Foundation
import Observation
import os

/// The sound of this Mac. A test can stand in for it.
@MainActor
public protocol MacSound {
    /// Whether the driver that a microphone needs is there.
    var hasMicrophone: Bool { get }
    /// What this Mac plays, with its own speaker silent until that is closed.
    func system(_ request: SoundRequest) async throws -> any ScreenSource
    /// Every app hears this until it is over.
    func play(_ voice: ScreenFeed) async throws
    /// Whether macOS uses the phone as the microphone by now.
    var usesPhone: Bool { get }
    /// The microphone from before counts again.
    func giveMicrophoneBack()
}

/// The phone as this Mac's microphone and speaker, while its person controls the Mac.
@MainActor @Observable
public final class SoundModel {
    /// The phone is the microphone right now.
    public private(set) var hearsPhone = false
    public private(set) var hasMicrophone: Bool
    /// Told when another microphone is in use.
    public var onMicrophone: (@MainActor () -> Void)?

    private let sound: any MacSound
    private let logger = Logger(subsystem: AppInfo.name, category: "sound")
    /// Only the newest voice counts, in case an old connection has not ended yet.
    private var voice = 0

    public init(sound: any MacSound) {
        self.sound = sound
        hasMicrophone = sound.hasMicrophone
    }

    /// Call after the driver was installed or removed.
    public func look() { hasMicrophone = sound.hasMicrophone }

    /// Nil if macOS does not let us have it.
    public func give(_ request: SoundRequest) async -> (any ScreenSource)? {
        do { return try await sound.system(request) } catch {
            logger.error("Could not take the Mac's sound: \(type(of: error))")
            return nil
        }
    }

    /// Returns once it is over. False if there is no driver for it.
    public func take(_ feed: ScreenFeed) async -> Bool {
        look()
        guard hasMicrophone else { return false }
        voice += 1
        let mine = voice
        let current = ScreenFeed(from: feed) { [weak self] in await self?.voice == mine }
        hearsPhone = true
        logger.notice("The phone is the microphone")
        // The first time, macOS can need more than a second. Whoever is told too early goes on with the old one.
        let telling = Task {
            let end = ContinuousClock.now + .seconds(8)
            while !sound.usesPhone, ContinuousClock.now < end, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            if !sound.usesPhone { logger.error("macOS did not take the phone as the microphone") }
            onMicrophone?()
        }
        defer {
            telling.cancel()
            // An old line can end after the phone is back on a new one, and must not take the microphone from that.
            if voice == mine {
                sound.giveMicrophoneBack()
                hearsPhone = false
                logger.notice("The phone is not the microphone any more")
                onMicrophone?()
            }
        }
        do {
            try await sound.play(current)
            return true
        } catch {
            logger.error("Could not use the phone's voice: \(type(of: error))")
            return false
        }
    }
}
