import Foundation
import Testing
@testable import AppModel
@testable import Core

@Suite struct WatchmanTests {
    private static let quiet = GuardSample(
        isLocked: true, idle: 500, hasPower: true, isLidOpen: true, wrongPasswords: 0, isPhoneInside: false
    )
    private let start = Date(timeIntervalSince1970: 1_000)

    /// Locked a minute ago, and nobody is there.
    private func watching() -> Watchman {
        var watchman = Watchman()
        _ = watchman.look(at: changed { $0.isLocked = false }, date: start)
        _ = watchman.look(at: Self.quiet, date: start + 1)
        _ = watchman.look(at: Self.quiet, date: start + 60)
        return watchman
    }

    private func changed(_ change: (inout GuardSample) -> Void) -> GuardSample {
        var sample = Self.quiet
        change(&sample)
        return sample
    }

    @Test func noticesWhatAThiefWouldDo() {
        let cases: [(GuardAlert.What, GuardSample)] = [
            (.touched, changed { $0.idle = 0.3 }),
            (.wrongPassword, changed { ($0.idle, $0.wrongPasswords) = (0.3, 1) }),
            (.unplugged, changed { $0.hasPower = false }),
            (.lidClosed, changed { $0.isLidOpen = false }),
            (.unlocked, changed { ($0.isLocked, $0.keys) = (false, 9) })
        ]
        for (what, sample) in cases {
            var watchman = watching()
            #expect(watchman.look(at: sample, date: start + 61) == .alert(what))
            // The same state is no news.
            #expect(watchman.look(at: sample, date: start + 62) == nil)
        }
        var watchman = watching()
        #expect(watchman.look(at: Self.quiet, date: start + 61) == nil)
    }

    @Test func leavesWhoeverLocksItInPeace() {
        var watchman = Watchman()
        _ = watchman.look(at: changed { ($0.isLocked, $0.idle) = (false, 0) }, date: start)
        #expect(watchman.look(at: changed { $0.idle = 0 }, date: start + 1) == nil)
        #expect(watchman.look(at: changed { ($0.idle, $0.hasPower) = (0, false) }, date: start + 5) == nil)
        #expect(watchman.look(at: changed { ($0.idle, $0.hasPower) = (4, false) }, date: start + 12) == nil)
        let later = watchman.look(at: changed { ($0.idle, $0.hasPower) = (0, false) }, date: start + 40)
        #expect(later == .alert(.touched))
    }

    @Test func tellsOfOneVisitOnceAndOfEachWrongPassword() {
        var watchman = watching()
        #expect(watchman.look(at: changed { $0.idle = 0 }, date: start + 61) == .alert(.touched))
        #expect(watchman.look(at: changed { $0.idle = 0 }, date: start + 90) == nil)
        for wrong in 1...3 {
            let sample = changed { ($0.idle, $0.wrongPasswords) = (0, wrong) }
            #expect(watchman.look(at: sample, date: start + 90 + Double(wrong)) == .alert(.wrongPassword))
        }
        let later = watchman.look(at: changed { ($0.idle, $0.wrongPasswords) = (0, 3) }, date: start + 154)
        #expect(later == .alert(.touched))
    }

    @Test func doesNotTakeThePhoneForAStranger() {
        var watchman = watching()
        let typing = changed { ($0.idle, $0.wrongPasswords, $0.isPhoneInside) = (0, 1, true) }
        #expect(watchman.look(at: typing, date: start + 61) == nil)
        #expect(watchman.look(at: changed { ($0.isLocked, $0.isPhoneInside) = (false, true) }, date: start + 62) == nil)
        // It has left, and the Mac has locked itself.
        #expect(watchman.look(at: changed { $0.idle = 1 }, date: start + 63) == nil)
        #expect(watchman.look(at: changed { $0.idle = 1 }, date: start + 80) == .alert(.touched))
    }

    @Test func stopsBeforeItFillsThePhone() {
        var watchman = watching()
        let count = (1...50).filter { wrong in
            watchman.look(at: changed { $0.wrongPasswords = wrong }, date: start + 60 + Double(wrong)) != nil
        }.count
        #expect(count == Watchman.most)
    }

    /// He saw a photo of himself each time he unlocked his own Mac.
    @Test func aFingerIsTheOwnersAndATypedPasswordIsAnyones() {
        var watchman = watching()
        // One key wakes the display.
        #expect(watchman.look(at: changed { ($0.isLocked, $0.keys) = (false, 1) }, date: start + 61) == .owner)
        watchman = watching()
        #expect(watchman.look(at: changed { ($0.idle, $0.keys) = (0, 3) }, date: start + 61) == .alert(.touched))
        #expect(
            watchman.look(at: changed { ($0.isLocked, $0.keys) = (false, 7) }, date: start + 65) == .alert(.unlocked)
        )
    }

    @Test func onlyKeysOfTheLastMinuteCanBeThePassword() {
        var watchman = Watchman()
        _ = watchman.look(at: changed { ($0.isLocked, $0.keys) = (false, 5_000) }, date: start)
        _ = watchman.look(at: changed { $0.keys = 5_100 }, date: start + 1)
        // Written on the unlocked Mac just before.
        #expect(watchman.look(at: changed { ($0.isLocked, $0.keys) = (false, 5_100) }, date: start + 8) == .owner)
        watchman = watching()
        _ = watchman.look(at: changed { $0.keys = 40 }, date: start + 70)
        #expect(watchman.look(at: changed { ($0.isLocked, $0.keys) = (false, 40) }, date: start + 140) == .owner)
    }
}
