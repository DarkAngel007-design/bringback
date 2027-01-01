import Foundation
import Testing
@testable import Core

private let examples = URL(filePath: #filePath)
    .deletingLastPathComponent().appending(path: "../../../../protocol/examples").standardized

@Suite(.timeLimit(.minutes(1))) final class TransferTests {
    private let mac: DeviceIdentity
    private let phone: DeviceIdentity
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Transfers \(UUID())")
    private var inbox: URL { folder.appending(path: "inbox") }

    init() throws {
        mac = try .generate()
        phone = try .generate()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func file(_ name: String, _ content: Data) throws -> URL {
        let file = folder.appending(path: name)
        try content.write(to: file)
        return file
    }

    private func sender(port: Int) -> FileSender {
        FileSender(
            identity: phone, host: "127.0.0.1", port: port, expecting: mac.fingerprint,
            pauses: [.milliseconds(10), .milliseconds(10)]
        )
    }

    private func startServer() async throws -> (LinkServer, Int) {
        let receiver = try FileReceiver(folder: inbox)
        let server = LinkServer(identity: mac, receiver: receiver) { [phone] in $0 == phone.fingerprint }
        return (server, try await server.start())
    }

    @Test func offerAgreesWithTheSharedExamples() throws {
        let valid = try Data(contentsOf: examples.appending(path: "valid/file.offer.json"))
        let invalid = try Data(contentsOf: examples.appending(path: "invalid/file.offer.json"))
        #expect(FileOffer(json: valid)?.name == "whiteboard 1.jpg")
        #expect(FileOffer(json: invalid) == nil)
    }

    @Test func replyAgreesWithTheSharedExamples() throws {
        let valid = try String(contentsOf: examples.appending(path: "valid/file.reply.json"), encoding: .utf8)
        let invalid = try String(contentsOf: examples.appending(path: "invalid/file.reply.json"), encoding: .utf8)
        #expect(FileReply(json: valid) == .send(from: 1_048_576))
        #expect(FileReply(json: invalid) == nil)
    }

    @Test func shareActionsAreExplicitAndValidated() throws {
        var offer = FileOffer(
            name: "meeting.m4a", size: 2, sha256: String(repeating: "a", count: 64), mimeType: "audio/mp4"
        )
        for action in ["open", "transcribe"] {
            offer.shareAction = action
            #expect(FileOffer(json: try offer.message())?.shareAction == action)
        }
        offer.shareAction = "unknown"
        #expect(FileOffer(json: try offer.message()) == nil)
    }

    @Test func offerSurvivesBeingSentAndRead() throws {
        let offer = FileOffer(
            name: "a.txt", size: 1, sha256: String(repeating: "a", count: 64), mimeType: "text/plain"
        )
        #expect(FileOffer(json: try offer.message()) == offer)
    }

    @Test(arguments: [0, 1, 262_144, 262_145, 5_000_000])
    func filesOfAnySizeArriveIntact(size: Int) async throws {
        let content = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let (server, port) = try await startServer()
        try await sender(port: port).send(try file("data.bin", content))
        #expect(try Data(contentsOf: inbox.appending(path: "data.bin")) == content)
        try await server.stop()
    }

    @Test func receivedFileIsMarkedAsComingFromElsewhere() async throws {
        let (server, port) = try await startServer()
        try await sender(port: port).send(try file("app.dmg", Data("x".utf8)))
        let values = try inbox.appending(path: "app.dmg").resourceValues(forKeys: [.quarantinePropertiesKey])
        #expect(values.quarantineProperties != nil)
        try await server.stop()
    }

    @Test func progressReachesTheEnd() async throws {
        let (server, port) = try await startServer()
        let (steps, record) = AsyncStream<FileSender.Progress>.makeStream()
        try await sender(port: port).send(try file("data.bin", Data(count: 1_000_000))) { record.yield($0) }
        record.finish()
        var last: FileSender.Progress?
        for await step in steps {
            #expect(step.sent > last?.sent ?? 0)
            last = step
        }
        #expect(last == .init(sent: 1_000_000, total: 1_000_000))
        try await server.stop()
    }

    @Test func cuttingOffHangsUpAtOnce() async throws {
        let server = LinkServer(
            identity: mac, limits: .init(), log: { _ in }, isTrusted: { _ in true },
            handler: { _ in
                try? await Task.sleep(for: .seconds(20))
                return LinkReply(status: 200)
            }
        )
        let port = try await server.start()
        let client = LinkClient(identity: phone)
        let waiting = Task { [mac] in
            try await client.get("/", host: "127.0.0.1", port: port, expecting: mac.fingerprint)
        }
        try await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        try await server.cutOff()
        await #expect(throws: (any Error).self) { try await waiting.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func givesUpWhenNobodyAnswers() async throws {
        let (server, port) = try await startServer()
        try await server.stop()
        let file = try file("a.txt", Data("x".utf8))
        await #expect(throws: TransferError.unreachable) { try await sender(port: port).send(file) }
    }

    /// Such as a disk that was full, or a folder that was locked, right at the end.
    @Test func aFileThatCouldNotBeSavedArrivesOnALaterTry() async throws {
        let (server, port) = try await startServer()
        let ready = try await PreparedFile(file("late.txt", Data("late".utf8)))
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: inbox.path)
        await #expect(throws: (any Error).self) { try await self.sender(port: port).send(ready) }
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inbox.path)
        try await sender(port: port).send(ready)
        #expect(try Data(contentsOf: inbox.appending(path: "late.txt")) == Data("late".utf8))
        try await server.stop()
    }

    @Test func aLaterTryIsTheSameFileAndNotASecondCopy() async throws {
        let prepared = try await PreparedFile(try file("a.txt", Data("x".utf8)))
        let (server, port) = try await startServer()
        try await sender(port: port).send(prepared)
        try await sender(port: port).send(prepared)
        let saved = try FileManager.default.contentsOfDirectory(atPath: inbox.path).filter { !$0.hasPrefix(".") }
        #expect(saved == ["a.txt"])
        try await server.stop()
    }

    @Test func foldersAndMissingFilesAreClearErrors() async throws {
        await #expect(throws: TransferError.isFolder) { try await sender(port: 1).send(folder) }
        await #expect(throws: TransferError.unreadable) {
            try await sender(port: 1).send(folder.appending(path: "missing"))
        }
    }

    @Test func fileThatShrinksWhileSendingIsNoticed() throws {
        let file = try file("a.txt", Data(count: 10))
        let slice = try FileSlice(file: file, from: 0, size: 20) { _ in }
        #expect(try slice.next()?.readableBytes == 10)
        #expect(throws: TransferError.fileChanged) { try slice.next() }
    }

    @Test func namesTheProtocolRefusesAreMadeSafe() {
        #expect(FileSender.safeName("a\\b\nc.txt") == "a_b_c.txt")
        #expect(FileSender.safeName("写真 📷.heic") == "写真 📷.heic")
    }

    @Test func veryLongNamesAreShortenedButKeepTheirEnding() throws {
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let name = String(repeating: "📷", count: 100) + ".heic"
        let first = try FileMover.move(try file("1", Data()), to: inbox, named: name)
        let second = try FileMover.move(try file("2", Data()), to: inbox, named: name)
        #expect(first != second)
        for url in [first, second] {
            #expect(url.pathExtension == "heic")
            #expect(url.lastPathComponent.utf8.count <= 255)
        }
    }

    @Test func onlyFilesThatStoppedLongAgoAreTidiedAway() throws {
        let manager = FileManager.default
        let old = inbox.appending(path: ".arriving/file_old"), new = inbox.appending(path: ".arriving/file_new")
        for place in [old, new] {
            try manager.createDirectory(at: place, withIntermediateDirectories: true)
            try Data().write(to: place.appending(path: "data"))
        }
        let longAgo = [FileAttributeKey.modificationDate: Date().addingTimeInterval(-8 * 86_400)]
        try manager.setAttributes(longAgo, ofItemAtPath: old.appending(path: "data").path)
        try manager.setAttributes(longAgo, ofItemAtPath: old.path)
        _ = try FileReceiver(folder: inbox)
        #expect(!manager.fileExists(atPath: old.path))
        #expect(manager.fileExists(atPath: new.path))
    }
}
