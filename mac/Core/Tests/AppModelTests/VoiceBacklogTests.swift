@testable import AppModel
@testable import Core
import Foundation
import Testing

@MainActor struct VoiceBacklogTests {
    /// 20 milliseconds, as the phone sends them.
    private let piece = Voice.rate / 50
    private let start = ContinuousClock.now

    @Test func everythingIsPlayedWhileThePlayerKeepsUp() {
        var backlog = VoiceBacklog()
        for index in 0..<500 {
            let now = start + .milliseconds(index * 20)
            #expect(backlog.add(piece, at: now) == .play)
            backlog.took(piece, at: now + .milliseconds(20))
        }
    }

    @Test func aLateVoiceIsLeftOut() {
        var backlog = VoiceBacklog()
        for _ in 0..<10 { #expect(backlog.add(piece, at: start) == .play) }
        #expect(backlog.add(piece, at: start) == .skip)
        backlog.took(piece, at: start)
        #expect(backlog.add(piece, at: start) == .play)
    }

    /// It once stopped after half a second, and every app heard only silence.
    @Test func aPlayerThatHasStoppedIsNoticed() {
        var backlog = VoiceBacklog()
        let steps = (0..<100).map { backlog.add(piece, at: start + .milliseconds($0 * 20)) }
        #expect(steps.prefix(10).allSatisfy { $0 == .play })
        #expect(steps[10...50].allSatisfy { $0 == .skip })
        #expect(steps.last == .stuck)
    }

    /// Nobody can speak while the network is away, and that is no reason to begin again.
    @Test func aPauseOfThePhoneIsNoTrouble() {
        var backlog = VoiceBacklog()
        #expect(backlog.add(piece, at: start) == .play)
        backlog.took(piece, at: start + .milliseconds(20))
        for _ in 0..<10 { #expect(backlog.add(piece, at: start + .seconds(30)) == .play) }
        #expect(backlog.add(piece, at: start + .seconds(30)) == .skip)
    }

    private struct NoPlayer: Error {}

    /// Stops after a few pieces, as the first player did on a real Mac.
    private final class WeakPlayer: VoicePlaying {
        private(set) var played = 0
        private(set) var isStopped = false

        func play(_ voice: Data) -> VoiceBacklog.Step {
            guard played < 3 else { return .stuck }
            played += 1
            return .play
        }

        func stop() { isStopped = true }
    }

    private func voice(pieces: Int) -> ScreenFeed {
        let left = Locked(pieces)
        return ScreenFeed {
            let isOver = left.with { $0 -= 1; return $0 < 0 }
            return isOver ? nil : ScreenPart(kind: .sound, data: Data([1, 0])).bytes
        }
    }

    @Test func aPlayerThatHasStoppedIsReplaced() async throws {
        var players: [WeakPlayer] = []
        try await playVoice(voice(pieces: 10)) {
            #expect(players.allSatisfy { $0.isStopped })
            players.append(WeakPlayer())
            return players[players.count - 1]
        }
        // The piece that finds a player stuck is lost.
        #expect(players.map(\.played) == [3, 3, 2])
        #expect(players.allSatisfy { $0.isStopped })
    }

    /// The phone is told then, and does not go on talking to nobody.
    @Test func withoutANewPlayerItFails() async {
        let player = WeakPlayer()
        var opened = 0
        await #expect(throws: NoPlayer.self) {
            try await playVoice(voice(pieces: 10)) {
                opened += 1
                guard opened == 1 else { throw NoPlayer() }
                return player
            }
        }
        #expect(player.isStopped)
    }
}
