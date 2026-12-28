import Core
import Foundation
import Observation

/// Makes the displays of this Mac black, without the phone seeing it. A test can stand in for it.
@MainActor
public protocol MacCurtain {
    /// False if that is not possible. Then nothing is covered. `onTouch` hears of every touch at this Mac, but
    /// never of what the phone does.
    func draw(onTouch: @escaping @MainActor () -> Void) async -> Bool
    func lift()
    /// No window can cover the lock screen. This darkens it as well, for the moment in which the phone types.
    func hideLockScreen(_ isHidden: Bool)
}

/// Keeps others in the room from seeing what the phone does on this Mac. See decision 076.
///
/// Whoever touches the Mac gets its lock screen, and never the work behind it.
@MainActor @Observable
public final class CurtainModel {
    public private(set) var isDrawn = false
    private let curtain: any MacCurtain
    private let screen: any MacLock
    private let patience: Duration
    private let settle: Duration
    private var staysUnlocked = false
    private var isPhoneUnlocking = false
    private var lastLock: ContinuousClock.Instant?
    private var lastUnlock: ContinuousClock.Instant?
    /// Goes up with each change, so that something late does not undo something new.
    private var turn = 0

    /// `patience` is how long macOS gets to lock, and `settle` how long it may take to say that it has unlocked.
    public init(
        curtain: any MacCurtain, screen: any MacLock, patience: Duration = .seconds(3), settle: Duration = .seconds(5)
    ) {
        self.curtain = curtain
        self.screen = screen
        self.patience = patience
        self.settle = settle
    }

    /// Returns whether it is black now.
    public func draw() async -> Bool {
        turn += 1
        staysUnlocked = false
        if isDrawn { return true }
        let mine = turn
        let isThere = await curtain.draw { [weak self] in self?.touched() }
        guard mine == turn else { return isDrawn }
        isDrawn = isThere
        return isThere
    }

    /// The person on the phone does not want it any more.
    public func lift() {
        turn += 1
        isDrawn = false
        curtain.lift()
    }

    /// The person on the phone wants this Mac to stay open after they leave.
    public func keepUnlocked() { staysUnlocked = true }

    /// Does the unlocking for the phone. Nobody in the room sees how long the password is, also without the curtain.
    public func unlocking(_ work: () async -> UnlockResult) async -> UnlockResult {
        isPhoneUnlocking = true
        curtain.hideLockScreen(true)
        defer {
            isPhoneUnlocking = false
            // If it did not work, somebody at the Mac may need to see it.
            curtain.hideLockScreen(false)
        }
        let result = await work()
        if result == .unlocked { lastUnlock = .now }
        return result
    }

    /// Call whenever this Mac was unlocked. If it was not the phone, its person is back.
    public func macUnlocked() {
        let isRecent = lastUnlock.map { ContinuousClock.now - $0 < settle } ?? false
        if isDrawn, !isPhoneUnlocking, !isRecent { lift() }
    }

    /// The phone has left, or was quiet for too long. The work may still be on the screen, so it locks first.
    public func phoneLeft() {
        guard isDrawn else { return }
        turn += 1
        let mine = turn
        if !staysUnlocked, !screen.isLocked { screen.lock() }
        Task {
            let end = ContinuousClock.now + patience
            while !staysUnlocked, !screen.isLocked, ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(10))
            }
            if mine == turn { lift() }
        }
    }

    private func touched() {
        // The lock screen is there to be used.
        guard isDrawn, !screen.isLocked else { return }
        if let lastLock, ContinuousClock.now - lastLock < patience { return }
        lastLock = .now
        // From here on, whoever unlocks it may be its person.
        lastUnlock = nil
        screen.lock()
    }
}
