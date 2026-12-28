import Foundation
import Testing
@testable import AppModel
@testable import Core

@MainActor private final class FakeCurtain: MacCurtain {
    var isThere = false
    var works = true
    var touch: () -> Void = {}

    func draw(onTouch: @escaping @MainActor () -> Void) async -> Bool {
        touch = onTouch
        isThere = works
        return works
    }

    func lift() { isThere = false }

    var hidesLockScreen = false
    func hideLockScreen(_ isHidden: Bool) { hidesLockScreen = isHidden }
}

@MainActor private final class FakeLock: MacLock {
    var isLocked = false
    var wrongPasswords: Int? = 0
    /// macOS takes a moment to lock.
    var delay: Duration?
    var locks = 0
    func type(_ password: String) async -> Bool { true }
    func lock() {
        locks += 1
        guard let delay else { return isLocked = true }
        Task {
            try? await Task.sleep(for: delay)
            isLocked = true
        }
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct CurtainModelTests {
    private let curtain = FakeCurtain()
    private let screen = FakeLock()

    private func model(patience: Duration = .milliseconds(100)) -> CurtainModel {
        CurtainModel(curtain: curtain, screen: screen, patience: patience, settle: .milliseconds(50))
    }

    private func wait(until isRight: () -> Bool) async throws {
        while !isRight() { try await Task.sleep(for: .milliseconds(2)) }
    }

    /// The point of it all: whoever touches the Mac must never see what the phone was doing.
    @Test func aTouchLocksAndNeverShowsTheWork() async throws {
        let model = model(patience: .seconds(20))
        screen.delay = .milliseconds(20)
        #expect(await model.draw())
        curtain.touch()
        #expect(curtain.isThere)
        // A hand makes many of these.
        curtain.touch()
        curtain.touch()
        try await wait { screen.isLocked }
        #expect(curtain.isThere && screen.locks == 1)
    }

    @Test func whoeverUnlocksItAtTheMacGetsTheScreenBack() async {
        let model = model()
        #expect(await model.draw())
        curtain.touch()
        screen.isLocked = false
        model.macUnlocked()
        #expect(!curtain.isThere && !model.isDrawn)
    }

    @Test func itStaysBlackWhenThePhoneUnlocks() async {
        let model = model()
        screen.isLocked = true
        #expect(await model.draw())
        let result = await model.unlocking {
            screen.isLocked = false
            model.macUnlocked()
            return .unlocked
        }
        // macOS may say so a little later.
        model.macUnlocked()
        #expect(result == .unlocked && curtain.isThere && model.isDrawn)
    }

    /// The dots would tell how long the password is. If it was wrong, somebody may need the lock screen.
    @Test(arguments: [UnlockResult.unlocked, .wrong, .paused, .failed])
    func nobodySeesThePhoneTyping(result: UnlockResult) async {
        let model = model()
        screen.isLocked = true
        #expect(await model.draw())
        #expect(!curtain.hidesLockScreen)
        _ = await model.unlocking {
            #expect(curtain.hidesLockScreen)
            return result
        }
        #expect(!curtain.hidesLockScreen)
    }

    /// The person may not mind that others see the screen. The password is another matter.
    @Test func alsoWithoutTheCurtainNobodySeesTheDots() async {
        let model = model()
        _ = await model.unlocking {
            #expect(curtain.hidesLockScreen)
            return .unlocked
        }
        #expect(!curtain.hidesLockScreen && !curtain.isThere && !model.isDrawn)
    }

    /// The phone has unlocked it, somebody touches it at once, and then its person is back with Touch ID.
    @Test func afterATouchItsPersonIsBackAtOnce() async {
        let model = model()
        screen.isLocked = true
        #expect(await model.draw())
        _ = await model.unlocking {
            screen.isLocked = false
            return .unlocked
        }
        curtain.touch()
        #expect(screen.isLocked)
        screen.isLocked = false
        model.macUnlocked()
        #expect(!curtain.isThere)
    }

    @Test func itLocksBeforeItGoesWhenThePhoneLeaves() async throws {
        let model = model(patience: .seconds(20))
        screen.delay = .milliseconds(20)
        #expect(await model.draw())
        model.phoneLeft()
        #expect(curtain.isThere)
        try await wait { !curtain.isThere }
        #expect(screen.isLocked && !model.isDrawn)
    }

    @Test func itDoesNotLockIfThePersonWantsItOpen() async throws {
        let model = model()
        #expect(await model.draw())
        model.keepUnlocked()
        model.phoneLeft()
        try await wait { !curtain.isThere }
        #expect(screen.locks == 0)
    }

    /// Nobody may be left with a black screen for good.
    @Test func itGoesAlsoIfMacOSDoesNotLock() async throws {
        let model = model()
        screen.delay = .seconds(600)
        #expect(await model.draw())
        model.phoneLeft()
        try await wait { !curtain.isThere }
    }

    @Test func aNewPhoneSessionKeepsIt() async throws {
        let model = model()
        screen.delay = .seconds(600)
        #expect(await model.draw())
        model.phoneLeft()
        #expect(await model.draw())
        try await Task.sleep(for: .milliseconds(200))
        #expect(curtain.isThere && model.isDrawn)
    }

    @Test func saysSoIfItCannotCover() async {
        curtain.works = false
        let model = model()
        #expect(await !model.draw())
        #expect(!model.isDrawn)
        // Then a touch is nobody's business.
        curtain.touch()
        #expect(screen.locks == 0)
    }
}
