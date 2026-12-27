import Foundation
import Testing
@testable import AppModel
@testable import Core

@Suite struct AlertPostTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private final class Phone: Sendable {
        let isHere = Locked(false)
        let got = Locked<[String]>([])

        func take(_ message: Data) throws {
            guard isHere.with({ $0 }) else { throw LinkError.closedEarly }
            let object = try JSONSerialization.jsonObject(with: message) as? [String: Any]
            let body = object?["body"] as? [String: Any]
            got.with { $0.append(body?["what"] as? String ?? "nothing") }
        }
    }

    @Test func waitsForThePhoneAndKeepsTheOrder() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = Phone()
        let post = AlertPost(folder: folder) { try phone.take($0) }
        let now = Date.now
        try await post.add(GuardAlert(.wrongPassword, at: now, photo: Data([1, 2])))
        try await post.add(GuardAlert(.touched, at: now - 60, photo: nil))
        // Nobody wants to hear of this one any more.
        try await post.add(GuardAlert(.unplugged, at: now - 31 * 24 * 60 * 60, photo: nil))
        #expect(await post.flush() == 2)

        // The app was closed in between.
        let later = AlertPost(folder: folder) { try phone.take($0) }
        phone.isHere.with { $0 = true }
        #expect(await later.flush() == 0)
        #expect(phone.got.with { $0 } == ["touched", "wrong_password"])
    }

    @Test func forgetsWhatWasForAnotherPhone() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let post = AlertPost(folder: folder) { _ in throw LinkError.closedEarly }
        try await post.add(GuardAlert(.touched, at: .now, photo: nil))
        await post.forget()
        #expect(await post.flush() == 0)
    }

    /// Too large for the phone, so the alert goes without it.
    @Test func leavesOutAPhotoThatIsTooLarge() {
        #expect(GuardAlert(.touched, at: .now, photo: Data(count: 3_000_000)).photo == nil)
        #expect(GuardAlert(.touched, at: .now, photo: Data(count: 200_000)).photo != nil)
    }

    @Test func theOwnersOwnTouchNeverReachesThePhone() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = Phone()
        phone.isHere.with { $0 = true }
        let post = AlertPost(folder: folder) { try phone.take($0) }
        let (mine, thief) = (GuardAlert(.touched, at: .now - 9, photo: nil), GuardAlert(.touched, at: .now, photo: nil))
        try await post.add(mine, isHeld: true)
        try await post.add(GuardAlert(.wrongPassword, at: .now, photo: nil))
        #expect(await post.flush() == 0)
        #expect(phone.got.with { $0 } == ["wrong_password"])
        await post.dropHeld()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        try await post.add(thief, isHeld: true)
        await post.release(thief.id)
        #expect(await post.flush() == 0)
        #expect(phone.got.with { $0 } == ["wrong_password", "touched"])
    }
}

@MainActor private final class FakeSenses: MacSenses {
    var now = GuardSample(
        isLocked: true, idle: 500, hasPower: true, isLidOpen: true, wrongPasswords: 0, isPhoneInside: false
    )
    private(set) var photos = 0
    var mayPhotograph: Bool { true }
    func sample() -> GuardSample { now }
    func askForCamera() async -> Bool { true }
    func photo() async throws -> Data {
        photos += 1
        return Data([1])
    }
    func stayAwake(_ isKept: Bool) {}
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct GuardModelTests {
    @Test(arguments: [true, false])
    func aTouchCountsOnlyIfNoFingerFollows(isOwner: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let senses = FakeSenses()
        let suite = "guard \(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = GuardModel(
            senses: senses, live: LivePhone(), folder: folder, defaults: defaults, pause: .milliseconds(5),
            ownerNeeds: .seconds(2)
        ) { nil }
        await model.turn(on: true)
        try await Task.sleep(for: .milliseconds(30))
        senses.now.idle = 0
        while senses.photos == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.waiting == 0)
        if isOwner {
            senses.now.isLocked = false
            try await Task.sleep(for: .seconds(3))
            #expect(model.waiting == 0)
        } else {
            // On a busy computer this takes a moment longer. The time limit ends it if it never comes.
            while model.waiting == 0 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(model.waiting == 1)
        }
        await model.turn(on: false)
    }
}
