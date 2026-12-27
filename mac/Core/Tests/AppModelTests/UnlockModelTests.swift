import Foundation
import Testing
@testable import AppModel
@testable import Core

/// Counts wrong passwords as macOS does, and takes only "right".
@MainActor private final class FakeLock: MacLock {
    var isLocked = true
    var wrongPasswords: Int? = 0
    var typed: [String] = []
    var isDeaf = false

    func type(_ password: String) async -> Bool {
        guard isLocked else { return false }
        typed.append(password)
        guard !isDeaf else { return true }
        if password == "right" { unlock() } else { wrongPasswords = wrongPasswords.map { $0 + 1 } }
        return true
    }

    func unlock() {
        isLocked = false
        wrongPasswords = 0
    }

    func lock() { isLocked = true }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct UnlockModelTests {
    private let screen = FakeLock()

    private func model() -> UnlockModel { UnlockModel(screen: screen, waits: .milliseconds(50)) }

    private func password(_ text: String) throws -> UnlockPassword {
        try #require(UnlockPassword(json: try JSONSerialization.data(withJSONObject: [
            "v": 1, "type": "unlock.ask", "id": "msg_test1", "body": ["password": text]
        ])))
    }

    @Test func unlocksAndLocksAgainWhenThePhoneLeaves() async throws {
        let model = model()
        #expect(await model.unlock(try password("right")) == .unlocked && !screen.isLocked)
        model.phoneLeft()
        #expect(screen.isLocked)
    }

    @Test func staysOpenIfThePersonWantsIt() async throws {
        let model = model()
        #expect(await model.unlock(try password("right")) == .unlocked)
        model.keepUnlocked()
        model.phoneLeft()
        #expect(!screen.isLocked)
        // Only this once.
        screen.lock()
        #expect(await model.unlock(try password("right")) == .unlocked)
        model.phoneLeft()
        #expect(screen.isLocked)
    }

    /// Whoever sits at the Mac must not be locked out by a phone that only looked.
    @Test func leavesItOpenIfThePhoneHasNotUnlockedIt() async throws {
        let model = model()
        screen.isLocked = false
        #expect(await model.unlock(try password("right")) == .unlocked)
        #expect(screen.typed.isEmpty)
        model.phoneLeft()
        #expect(!screen.isLocked)
    }

    @Test func stopsAfterThreeWrongOnesUntilSomebodyUnlocksIt() async throws {
        let model = model()
        for _ in 0..<3 { #expect(await model.unlock(try password("guess")) == .wrong) }
        #expect(await model.unlock(try password("right")) == .paused)
        #expect(screen.typed.count == 3)
        // At the Mac, and locked again later.
        screen.unlock()
        screen.lock()
        #expect(await model.unlock(try password("right")) == .unlocked)
    }

    @Test func saysSoIfNothingHappens() async throws {
        screen.isDeaf = true
        #expect(await model().unlock(try password("right")) == .failed)
        #expect(screen.typed.count == 1)
    }
}
