import AppModel
@testable import Core
import Foundation
import Testing

/// Reports whatever the test says about the phone.
private final class TestFinder: PhoneFinder, @unchecked Sendable {
    private let lock = NSLock()
    private var current = PhoneSighting.lost
    private var watchers: [AsyncStream<PhoneSighting>.Continuation] = []

    func say(_ sighting: PhoneSighting) {
        lock.withLock {
            current = sighting
            watchers.forEach { $0.yield(sighting) }
        }
    }

    func look(for phone: Fingerprint) -> AsyncStream<PhoneSighting> {
        AsyncStream { watcher in
            lock.withLock {
                watchers.append(watcher)
                watcher.yield(current)
            }
        }
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) final class SendModelTests {
    private let mac: DeviceIdentity
    private let phone: DeviceIdentity
    private let finder = TestFinder()
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Sending \(UUID())")
    private var network: NetworkAccess?
    private let suite = "sending \(UUID())"
    private var inbox: URL { folder.appending(path: "phone") }

    init() throws {
        mac = try .generate()
        phone = try .generate()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func model(
        paired: Bool = true, explained: Bool = true, linger: Duration = .seconds(30)
    ) throws -> SendModel {
        let network = NetworkAccess(defaults: try #require(UserDefaults(suiteName: suite)))
        let saved = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        let model = SendModel(
            pair: { [mac] in paired ? (mac, saved) : nil }, network: network, finder: finder,
            pause: .milliseconds(20), linger: linger
        )
        if explained { network.proceed() }
        self.network = network
        return model
    }

    private func file(_ name: String, _ content: String = "content") throws -> URL {
        let file = folder.appending(path: name)
        try Data(content.utf8).write(to: file)
        return file
    }

    @Test func finderWaitsForPairingThenUsesTheSameQueue() throws {
        let sending = try model()
        let finder = FinderSend(sending: sending)
        let first = try file("one two.txt")
        let second = try file("三.txt")
        let third = try file("four.txt")
        #expect(finder.accept([first, second]))
        #expect(finder.accept([third]))
        #expect(sending.items.isEmpty)
        finder.pairingLoaded()
        finder.pairingLoaded()
        #expect(sending.items.map(\.url) == [first, second, third])
        #expect(finder.accept([first]))
        #expect(sending.items.map(\.url) == [first, second, third, first])
    }

    @Test func finderRejectsInvalidSelectionsAndUnpairedSends() throws {
        let sending = try model(paired: false)
        let finder = FinderSend(sending: sending)
        let local = try file("sample")
        let remote = try #require(URL(string: "https://example.org/file"))
        #expect(!finder.accept([]))
        #expect(!finder.accept([local, remote]))
        finder.pairingLoaded()
        #expect(sending.headline == nil)
        #expect(finder.accept([local]))
        #expect(sending.headline == .notPaired)
        #expect(sending.items.isEmpty)
    }

    /// The phone's side: Core's own server and receiver, with the roles swapped.
    private func startPhone(freeSpace: Int64 = .max) async throws -> (LinkServer, PhoneAddress) {
        let receiver = try FileReceiver(folder: inbox, freeSpace: { _ in freeSpace })
        let server = LinkServer(identity: phone, receiver: receiver) { [mac] in $0 == mac.fingerprint }
        return (server, PhoneAddress(host: "127.0.0.1", port: try await server.start()))
    }

    private func wait(_ model: SendModel, until isRight: (SendModel) -> Bool) async throws {
        while !isRight(model) { try await Task.sleep(for: .milliseconds(5)) }
    }

    private func arrived() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: inbox.path).filter { !$0.hasPrefix(".") }.sorted()
    }

    @Test func waitsForThePhoneThenSendsEverything() async throws {
        let model = try model()
        model.add([try file("a.txt"), try file("b.txt")])
        #expect(model.headline == .waiting(phone: "Pixel 8", count: 2))
        let (server, address) = try await startPhone()
        finder.say(.found(address))
        try await wait(model) { $0.items.allSatisfy { $0.status == .sent } }
        #expect(model.headline == .sent(name: "b.txt"))
        #expect(try arrived() == ["a.txt", "b.txt"])
        try await server.stop()
    }

    @Test func sentFilesDisappearAfterAMoment() async throws {
        let model = try model(linger: .milliseconds(20))
        let (server, address) = try await startPhone()
        finder.say(.found(address))
        model.add([try file("a.txt")])
        try await wait(model) { $0.items.isEmpty }
        #expect(model.headline == nil)
        #expect(try arrived() == ["a.txt"])
        try await server.stop()
    }

    @Test func explainsTheNetworkBeforeLookingForThePhone() async throws {
        let model = try model(explained: false)
        let (server, address) = try await startPhone()
        finder.say(.found(address))
        model.add([try file("a.txt")])
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.headline == .explainNetwork)
        #expect(model.items.map(\.status) == [.waiting])
        network?.proceed()
        try await wait(model) { $0.items.allSatisfy { $0.status == .sent } }
        try await server.stop()
    }

    @Test func blockedNetworkSaysSoUntilItIsAllowed() async throws {
        let model = try model()
        finder.say(.notAllowed)
        model.add([try file("a.txt")])
        try await wait(model) { $0.headline == .networkBlocked }
        let (server, address) = try await startPhone()
        finder.say(.found(address))
        try await wait(model) { $0.items.allSatisfy { $0.status == .sent } }
        try await server.stop()
    }

    @Test func droppingWithoutAPhoneSaysSoAndKeepsNothing() async throws {
        let model = try model(paired: false, linger: .milliseconds(50))
        model.isDragging = true
        #expect(model.headline == .notPaired)
        model.isDragging = false
        model.add([try file("a.txt")])
        #expect(model.headline == .notPaired)
        #expect(model.items.isEmpty)
        try await wait(model) { $0.headline == nil }
    }

    @Test func refusalIsShownAndTheNextFileStillGoes() async throws {
        let model = try model()
        let (server, address) = try await startPhone(freeSpace: 100_000_001)
        finder.say(.found(address))
        model.add([try file("big.txt", "far too long"), try file("s.txt", "s")])
        try await wait(model) { $0.items.last?.status == .sent }
        guard case .failed("big.txt", let notice) = model.headline else {
            return #expect(Bool(false), "expected the refusal first")
        }
        #expect(notice.title.contains("not enough free space"))
        model.clearFailed()
        #expect(model.headline == .sent(name: "s.txt"))
        try await server.stop()
    }

    @Test func folderIsAClearError() async throws {
        let model = try model()
        let (server, address) = try await startPhone()
        finder.say(.found(address))
        model.add([folder])
        try await wait(model) { if case .failed = $0.headline { true } else { false } }
        try await server.stop()
    }

    @Test func waitingFileCanBeRemoved() async throws {
        let model = try model()
        model.add([try file("a.txt"), try file("b.txt")])
        model.remove(try #require(model.items.first).id)
        let (server, address) = try await startPhone()
        finder.say(.found(address))
        try await wait(model) { $0.items.allSatisfy { $0.status == .sent } }
        #expect(try arrived() == ["b.txt"])
        try await server.stop()
    }

    @Test func cancellingHalfwayLeavesNothingOnThePhoneAndTheNextFileGoes() async throws {
        let model = try model()
        let film = folder.appending(path: "film.mp4")
        try Data().write(to: film)
        // Takes long enough to be caught on its way, and no space on the disk.
        let handle = try FileHandle(forWritingTo: film)
        try handle.truncate(atOffset: 600_000_000)
        try handle.close()
        let (server, address) = try await startPhone()
        finder.say(.found(address))
        model.add([film, try file("b.txt")])
        try await wait(model) { if case .sending(let done) = $0.items.first?.status { done > 0 } else { false } }
        model.removeCurrent()
        #expect(model.items.map(\.name) == ["b.txt"])
        try await wait(model) { $0.items.allSatisfy { $0.status == .sent } }
        #expect(try arrived() == ["b.txt"])
        while try !halves().isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        try await server.stop()
    }

    /// What is left of files that have not fully arrived.
    private func halves() throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: inbox.appending(path: ".arriving").path)
            .filter { $0.hasSuffix("/data") }
    }

    @Test func waitingFileGoesToANewlyPairedPhone() async throws {
        let stranger = PairedPhone(fingerprint: try DeviceIdentity.generate().fingerprint, name: "Old phone")
        var paired = stranger
        let network = NetworkAccess(defaults: try #require(UserDefaults(suiteName: suite)))
        network.proceed()
        let model = SendModel(
            pair: { [mac] in (mac, paired) }, network: network, finder: finder, pause: .milliseconds(20)
        )
        model.add([try file("a.txt")])
        #expect(model.headline == .waiting(phone: "Old phone", count: 1))
        paired = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        model.phoneChanged()
        let (server, address) = try await startPhone()
        finder.say(.found(address))
        try await wait(model) { $0.items.allSatisfy { $0.status == .sent } }
        #expect(try arrived() == ["a.txt"])
        try await server.stop()
    }

    @Test func draggingShowsWhereToDrop() throws {
        let model = try model()
        model.isDragging = true
        #expect(model.headline == .drop(phone: "Pixel 8"))
    }
}
