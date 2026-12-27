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
}
