import AppModel
@testable import Core
import Foundation
import Testing

/// Remembers what was announced, and whether it still is.
private final class TestAnnouncer: MacAnnouncer, @unchecked Sendable {
    final class Announcement {
        let ended: @Sendable () -> Void
        init(ended: @escaping @Sendable () -> Void) { self.ended = ended }
        deinit { ended() }
    }

    private let lock = NSLock()
    private var current: Int?
    var port: Int? { lock.withLock { current } }

    func announce(_ mac: Fingerprint, port: Int, result: @escaping @Sendable (Bool) -> Void) -> AnyObject? {
        lock.withLock { current = port }
        result(true)
        return Announcement { [self] in lock.withLock { current = nil } }
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) final class ReceiveModelTests {
    private let mac: DeviceIdentity
    private let phone: DeviceIdentity
    private let paired: PairedPhone
    private let announcer = TestAnnouncer()
    private let network: NetworkAccess
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Receiving \(UUID())")
    private let suite = "receiving \(UUID())"

    init() throws {
        mac = try .generate()
        phone = try .generate()
        paired = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        network = NetworkAccess(defaults: try #require(UserDefaults(suiteName: suite)))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private var inbox: URL { folder.appending(path: "Bringback") }

    private func model(folder: URL? = nil, linger: Duration = .seconds(30)) -> ReceiveModel {
        ReceiveModel(
            network: network, folder: folder ?? inbox, announcer: announcer, bindTo: "127.0.0.1", linger: linger
        )
    }

    private func trust() -> TrustCheck { { [phone] in $0 == phone.fingerprint } }

    private func wait(until isRight: () -> Bool) async throws {
        while !isRight() { try await Task.sleep(for: .milliseconds(5)) }
    }

    /// Sends a file as the phone would, to whatever port is announced.
    private func send(_ name: String, _ content: Data = Data("content".utf8)) async throws {
        try await wait { announcer.port != nil }
        let file = folder.appending(path: name)
        try content.write(to: file)
        let sender = FileSender(
            identity: phone, host: "127.0.0.1", port: try #require(announcer.port), expecting: mac.fingerprint,
            pauses: [.milliseconds(10)]
        )
        try await sender.send(file)
    }

    @Test func receivesFilesAndShowsThem() async throws {
        network.proceed()
        let model = model()
        model.phoneChanged((mac, paired), trust: trust())
        try await send("a.txt")
        try await send("b.txt")
        try await wait { model.recent.count == 2 }
        let files = ["a.txt", "b.txt"].map { inbox.appending(path: $0) }
        #expect(model.headline == .received(files))
        #expect(model.recent == files.reversed())
        #expect(try Data(contentsOf: files[0]) == Data("content".utf8))
        model.dismiss()
        #expect(model.headline == nil)
        #expect(model.recent.count == 2)
    }

    @Test func arrivedFilesLeaveTheNotchAfterAMoment() async throws {
        network.proceed()
        let model = model(linger: .milliseconds(20))
        model.phoneChanged((mac, paired), trust: trust())
        try await send("a.txt")
        try await wait { model.recent.count == 1 && model.headline == nil }
    }

    @Test func filesStayWhileThePersonPointsAtThem() async throws {
        network.proceed()
        let model = model(linger: .milliseconds(150))
        model.phoneChanged((mac, paired), trust: trust())
        try await send("a.txt")
        // While it still arrives, there is nothing to point at yet.
        try await wait { model.recent.count == 1 }
        model.hold(true)
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.headline == .received(model.recent))
        model.hold(false)
        try await wait { model.headline == nil }
    }

    @Test func announcesOnlyAfterTheExplanation() async throws {
        let model = model()
        model.phoneChanged((mac, paired), trust: trust())
        try await wait { network.isAsking }
        #expect(announcer.port == nil)
        network.proceed()
        #expect(announcer.port != nil)
    }

    @Test func stopsWhenThePhoneIsRemoved() async throws {
        network.proceed()
        let model = model()
        model.phoneChanged((mac, paired), trust: trust())
        try await wait { announcer.port != nil }
        let port = try #require(announcer.port)
        model.phoneChanged(nil, trust: { _ in false })
        try await wait { announcer.port == nil }
        let client = LinkClient(identity: phone)
        await #expect(throws: (any Error).self) {
            try await client.get("/v1/hello", host: "127.0.0.1", port: port, expecting: mac.fingerprint)
        }
    }

    @Test func folderThatCannotBeUsedIsAClearProblem() async throws {
        network.proceed()
        let blocked = folder.appending(path: "a file, not a folder")
        try Data().write(to: blocked)
        let model = model(folder: blocked)
        model.phoneChanged((mac, paired), trust: trust())
        try await wait { if case .problem = model.headline { true } else { false } }
        #expect(announcer.port == nil)
    }
}
