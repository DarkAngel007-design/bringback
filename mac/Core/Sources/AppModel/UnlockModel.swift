import Core
import Foundation
import os

/// The lock screen of this Mac. A test can stand in for it.
@MainActor
public protocol MacLock {
    var isLocked: Bool { get }
    /// How many wrong passwords macOS has counted since the last right one. Nil if it does not say.
    var wrongPasswords: Int? { get }
    /// Types it and presses return, only while the lock screen is there. False if it was not.
    func type(_ password: String) async -> Bool
    func lock()
}

/// Unlocks this Mac for the phone, and locks it again when the phone leaves. See decision 060.
@MainActor
public final class UnlockModel {
    private let screen: any MacLock
    private let waits: Duration
    private let logger = Logger(subsystem: AppInfo.name, category: "unlock")
    private var misses = 0
    private var isBusy = false
    /// Unlocked by the phone, and nobody has to be here.
    private var isFromAway = false

    /// `waits` is how long macOS gets to decide about a password.
    public init(screen: any MacLock, waits: Duration = .seconds(6)) {
        self.screen = screen
        self.waits = waits
    }

    public func unlock(_ password: UnlockPassword) async -> UnlockResult {
        guard screen.isLocked else { return .unlocked }
        guard !isBusy else { return .failed }
        let before = screen.wrongPasswords
        // Somebody has given the right one since.
        if before == 0 { misses = 0 }
        guard misses < 3 else { return .paused }
        isBusy = true
        defer { isBusy = false }
        guard await screen.type(password.text) else { return screen.isLocked ? .failed : .unlocked }
        let result = await decision(before: before)
        switch result {
        case .unlocked:
            misses = 0
            isFromAway = true
        case .wrong: misses += 1
        default: break
        }
        logger.info("The phone wanted to unlock this Mac: \(result.rawValue, privacy: .public)")
        return result
    }

    /// The phone has left, or was quiet for too long.
    public func phoneLeft() {
        guard isFromAway else { return }
        isFromAway = false
        if !screen.isLocked { screen.lock() }
    }

    /// The person on the phone has chosen so. The usual time for locking still counts.
    public func keepUnlocked() { isFromAway = false }

    private func decision(before: Int?) async -> UnlockResult {
        let end = ContinuousClock.now + waits
        while ContinuousClock.now < end {
            if !screen.isLocked { return .unlocked }
            if let before, let now = screen.wrongPasswords, now > before { return .wrong }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return screen.isLocked ? .failed : .unlocked
    }
}
