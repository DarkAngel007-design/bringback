import AppKit
import AppModel
import Core

/// Tells Spotify or Music to play. macOS asks the person once for each of the two.
///
/// Not with the key on the keyboard: that one pauses if something already plays.
enum MusicPlayer {
    /// Returns the player that was told.
    static func tell(_ wish: MacAction.MediaWish, player: MacAction.Player?) async throws -> MacAction.Player {
        guard let player = player ?? usual else { throw HandsTrouble(.noPlayer) }
        let isOpen = running(player) != nil
        guard isOpen || wish == .play else { return player }
        if !isOpen {
            guard let place = place(of: player) else { throw HandsTrouble(.noPlayer) }
            let quietly = NSWorkspace.OpenConfiguration()
            quietly.activates = false
            _ = try await NSWorkspace.shared.openApplication(at: place, configuration: quietly)
        }
        // "Open Spotify and play": it runs already, but only since a moment ago.
        let age = running(player)?.launchDate.map { Date.now.timeIntervalSince($0) } ?? 0
        try await Task.detached { try await Remote(player: player).tell(wish, isFresh: age < 30) }.value
        return player
    }

    /// The one that is open, or else the one that this Mac has. Every Mac has Music, so Spotify was somebody's choice.
    private static var usual: MacAction.Player? {
        let all = MacAction.Player.allCases
        return all.first { running($0) != nil } ?? all.first { place(of: $0) != nil }
    }

    private static func running(_ player: MacAction.Player) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: player.bundle).first { !$0.isTerminated }
    }

    private static func place(of player: MacAction.Player) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundle)
    }
}

/// The commands that both apps publish in their dictionaries. Waits for answers, so never on the main thread.
private struct Remote: Sendable {
    let player: MacAction.Player

    func tell(_ wish: MacAction.MediaWish, isFresh: Bool) async throws {
        try await askForPermission()
        guard wish == .play else {
            try send(player.suite, code(of: wish))
            return
        }
        // A player that has just been opened answers before it is able to play, and even one that was open for hours
        // needs a second. Asking again and again could begin it anew each time.
        let end = ContinuousClock.now + (isFresh ? .seconds(20) : .seconds(6))
        var next = ContinuousClock.now
        var trouble: (any Error)?
        while ContinuousClock.now < end {
            do {
                if try isPlaying { return }
                if ContinuousClock.now >= next {
                    try send(player.suite, code(of: wish))
                    next = .now + .seconds(2)
                }
                trouble = nil
            } catch { trouble = error }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw trouble ?? HandsTrouble(.nothingToPlay(player.rawValue))
    }

    private func askForPermission() async throws {
        let target = NSAppleEventDescriptor(bundleIdentifier: player.bundle)
        let end = ContinuousClock.now + .seconds(8)
        while true {
            let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
            switch Int(status) {
            case Int(noErr): return
            // It is still starting.
            case Int(procNotFound) where ContinuousClock.now < end: try await Task.sleep(for: .milliseconds(200))
            case Int(errAEEventNotPermitted): throw HandsTrouble(.mayNotControl(player.rawValue))
            default: throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
            }
        }
    }

    private var isPlaying: Bool {
        get throws {
            let what = NSAppleEventDescriptor.record().coerce(toDescriptorType: typeAERecord) ?? .record()
            what.setDescriptor(.init(typeCode: typeProperty), forKeyword: AEKeyword(keyAEDesiredClass))
            what.setDescriptor(.init(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
            what.setDescriptor(.init(typeCode: letters("pPlS")), forKeyword: AEKeyword(keyAEKeyData))
            what.setDescriptor(.null(), forKeyword: AEKeyword(keyAEContainer))
            guard let object = what.coerce(toDescriptorType: typeObjectSpecifier) else { return false }
            let answer = try send(letters("core"), letters("getd"), object)
            return answer.paramDescriptor(forKeyword: keyDirectObject)?.enumCodeValue == letters("kPSP")
        }
    }

    @discardableResult
    private func send(
        _ suite: AEEventClass, _ code: AEEventID, _ object: NSAppleEventDescriptor? = nil
    ) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: suite, eventID: code, targetDescriptor: .init(bundleIdentifier: player.bundle),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
        )
        if let object { event.setParam(object, forKeyword: keyDirectObject) }
        return try event.sendEvent(options: .waitForReply, timeout: 3)
    }

    private func code(of wish: MacAction.MediaWish) -> AEEventID {
        switch wish {
        case .play: letters("Play")
        case .pause: letters("Paus")
        case .next: letters("Next")
        case .previous: letters("Prev")
        }
    }
}

extension MacAction.Player {
    fileprivate var bundle: String {
        switch self {
        case .spotify: "com.spotify.client"
        case .music: "com.apple.Music"
        }
    }

    fileprivate var suite: AEEventClass {
        switch self {
        case .spotify: letters("spfy")
        case .music: letters("hook")
        }
    }
}

/// Four letters as one number, as these commands are written.
private func letters(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
