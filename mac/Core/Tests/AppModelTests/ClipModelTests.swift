import Foundation
import Testing
@testable import AppModel
@testable import Core

@MainActor private final class FakeClipboard: Clipboard {
    private(set) var content: String?
    private(set) var isSecret = false
    private(set) var changes = 0

    func read() -> String? { content }

    func write(_ text: String, isSecret: Bool) {
        content = text
        self.isSecret = isSecret
        changes += 1
    }

    func clear() {
        content = nil
        changes += 1
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct ClipModelTests {
    private let clipboard = FakeClipboard()
    private let live = LivePhone()

    @Test func textLandsInTheClipboardAndLinksOpen() throws {
        var opened: [URL] = []
        let model = ClipModel(clipboard: clipboard, live: live, pair: { nil }, open: { opened.append($0) })
        model.take(try #require(SentText("Milk\nBread")))
        #expect(clipboard.content == "Milk\nBread")
        #expect(model.headline == .copied("Milk"))
        #expect(opened.isEmpty)

        // A link that was only copied is not opened.
        model.take(try #require(SentText("https://example.com/a")))
        #expect(opened.isEmpty)
        model.take(try #require(SentText("https://example.com/a", opens: true)))
        #expect(opened == [URL(string: "https://example.com/a")])
        #expect(model.headline == .opened(host: "example.com"))
    }

    @Test func aCodeIsClearedAgain() async throws {
        let model = ClipModel(
            clipboard: clipboard, live: live, pair: { nil }, codeLasts: .milliseconds(80), open: { _ in }
        )
        model.take(try #require(SentText("482913")))
        #expect(clipboard.isSecret)
        #expect(model.headline == .code)
        // A busy Mac takes longer. If it never happens, the time limit ends the test.
        while clipboard.content != nil { try await Task.sleep(for: .milliseconds(10)) }

        // Unless something else was copied by then.
        model.take(try #require(SentText("482913")))
        clipboard.write("mine", isSecret: false)
        try await Task.sleep(for: .milliseconds(400))
        #expect(clipboard.content == "mine")
    }

    @Test func sendingSaysWhatIsWrong() async throws {
        let model = ClipModel(clipboard: clipboard, live: live, pair: { nil }, open: { _ in })
        await model.send()
        #expect(model.headline == .failed(.nothingCopied))
        clipboard.write(String(repeating: "a", count: SentText.longest + 1), isSecret: false)
        await model.send()
        #expect(model.headline == .failed(.tooLong))
        clipboard.write("hello", isSecret: false)
        await model.send()
        #expect(model.headline == .failed(.phoneAway))
    }

    /// An earlier version of the phone app refuses a text with a date in it.
    @Test func anOlderPhoneIsNamedWhenItCannotTakeAnEntry() async throws {
        let mac = try DeviceIdentity.generate()
        let phone = try DeviceIdentity.generate()
        let paired = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        let model = ClipModel(clipboard: clipboard, live: live, pair: { (mac, paired) }, open: { _ in })
        let gym = try #require(SentText(calendar: "Gym", day: "2030-01-02", time: "18:00"))
        #expect(await model.send(entry: gym) == .phoneAway)
        for (status, trouble) in [(400, Notice.phoneIsOlder), (200, nil)] {
            let server = LinkServer(
                identity: phone, limits: .init(), log: { _ in }, isTrusted: { $0 == mac.fingerprint },
                handler: { request in
                    _ = await request.body.message()
                    return LinkReply(status: status)
                }
            )
            let port = try await server.start()
            let line = live.opened {}
            _ = live.received(.ready(port: port), on: line, from: "127.0.0.1")
            #expect(await model.send(entry: gym) == trouble)
            try await server.stop()
        }
        #expect(model.headline == nil)
    }

    /// Over the real link, with the phone's side played by another server of ours.
    @Test func textGoesToThePairedPhone() async throws {
        let mac = try DeviceIdentity.generate()
        let phone = try DeviceIdentity.generate()
        let (texts, taken) = AsyncStream<SentText>.makeStream()
        let server = LinkServer(identity: phone, takeText: { taken.yield($0) }, isTrusted: { $0 == mac.fingerprint })
        let port = try await server.start()
        let line = live.opened {}
        _ = live.received(.ready(port: port), on: line, from: "127.0.0.1")
        let paired = PairedPhone(fingerprint: phone.fingerprint, name: "Pixel 8")
        let model = ClipModel(clipboard: clipboard, live: live, pair: { (mac, paired) }, open: { _ in })
        clipboard.write("https://example.com", isSecret: false)
        await model.send()
        #expect(model.headline == .sent)
        for await text in texts {
            #expect(text == SentText("https://example.com", opens: true))
            break
        }
        try await server.stop()
    }
}
