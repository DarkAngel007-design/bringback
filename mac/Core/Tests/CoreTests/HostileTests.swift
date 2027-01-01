@testable import Core
import Foundation
import NIOCore
import NIOPosix
import Testing

/// What somebody would send who wants to break in. Each of these worked before the review of 2026-12-28.
@Suite(.timeLimit(.minutes(1))) struct HostileTests {
    /// As deep as a short message can be. One in the other, objects used up the memory for calls.
    private static let deep = Data(String(repeating: #"{"a":"#, count: 3_000).utf8)

    @Test func deepMessagesDoNotEndTheApp() async {
        // On the small stack that all of this runs on in the app.
        await Task.detached {
            #expect(FileOffer(json: Self.deep) == nil)
            #expect(LiveMessage(json: Self.deep) == nil)
            #expect(SentText(json: Self.deep) == nil)
            #expect(PairRequest(json: Self.deep) == nil)
            #expect(RemoteMessage(json: Self.deep) == nil)
            #expect(DeskMessage(json: Self.deep) == nil)
            #expect(UnlockPassword(json: Self.deep) == nil)
            #expect(DisplayRequest(json: Self.deep) == nil)
            #expect(SoundRequest(json: Self.deep) == nil)
            #expect(PlanDecision(json: Self.deep) == nil)
            #expect(FileReply(json: String(repeating: #"{"a":"#, count: 3_000)) == nil)
        }.value
    }

    @Test func depthIsCountedOnlyOutsideOfText() throws {
        let brackets = String(repeating: "[{", count: 500)
        #expect(MessageText.object(Data(#"{"a":"\#(brackets)\"[["}"#.utf8))?["a"] as? String == brackets + "\"[[")
        #expect(MessageText.object(Data("[1]".utf8)) == nil)
        // Foundation would read this as well, and the count would be wrong.
        #expect(MessageText.object(try #require(#"{"a":1}"#.data(using: .utf16LittleEndian))) == nil)
    }

    @Test(arguments: [9_223_372_036_854_775_807, 9_223_372_036_804_775_807, 9_007_199_254_740_992])
    func aFileCannotBeLargerThanTheSchemaSays(size: Int64) throws {
        let hash = String(repeating: "a", count: 64)
        let offer = FileOffer(name: "a", size: size, sha256: hash, mimeType: "text/plain")
        #expect(FileOffer(json: try offer.message()) == nil)
        let most = FileOffer(name: "a", size: FileOffer.largest, sha256: hash, mimeType: "text/plain")
        #expect(FileOffer(json: try most.message()) != nil)
    }

    @Test(arguments: [
        ("photo\u{202E}gpj.app", "photogpj.app"),
        ("bill.pdf\u{200B}.command", "bill.pdf.command"), (".zshrc", "_.zshrc"),
        ("\u{FEFF}.a", "_.a"), ("\u{200B}", "file"), ("  ", "file"), ("👨\u{200D}👩\u{200D}👧.jpg",
        "👨\u{200D}👩\u{200D}👧.jpg"),
        ("می\u{200C}خواهم.txt", "می\u{200C}خواهم.txt"), ("résumé 名.pdf", "résumé 名.pdf")
    ])
    func namesCannotPretend(name: String, shown: String) { #expect(FileOffer.clean(name) == shown) }

    @Test(arguments: [
        "http://192.168.1.1/reboot", "http://127.0.0.1:631/", "http://localhost/", "http://[::1]:8080/",
        "http://127.1/",
        "http://2130706433/", "http://0x7f.0.0.1/", "http://10.0.0.1/", "http://172.20.1.1/",
        "http://169.254.169.254/",
        "http://fritz.box/", "http://router/", "http://nas.local/", "http://a.localhost/", "http://[fe80::1]/",
        "http://[fd00::1]/", "http://[::ffff:192.168.1.1]/", "http://0/", "http://NAS.LOCAL./",
        "http://user:pw@10.1.1.1/"
    ])
    func linksToDevicesAtHomeAreNotOpened(link: String) throws {
        let sent = try #require(SentText(link, opens: true))
        #expect(sent.isNearby)
    }

    @Test(arguments: [
        "https://example.com/192.168.1.1", "https://8.8.8.8/", "https://172.32.0.1/", "https://local.example.com",
        "https://[2606:4700::1111]/", "https://www.youtube.com/watch?v=1", "https://10.example.com/"
    ])
    func otherLinksAre(link: String) throws {
        let sent = try #require(SentText(link, opens: true))
        #expect(sent.opens && !sent.isNearby)
    }

    @Test func silentStrangersDoNotKeepThePhoneOut() async throws {
        let mac = try DeviceIdentity.generate(), phone = try DeviceIdentity.generate()
        // They would stay for a minute, and the test would not wait for that.
        let limits = LinkServer.Limits(connect: .minutes(1), mostComing: 10)
        let server = LinkServer(
            identity: mac, limits: limits, log: { _ in }, isTrusted: { $0 == phone.fingerprint },
            handler: { _ in LinkReply(status: 200) }
        )
        let port = try await server.start()
        var strangers: [any Channel] = []
        for _ in 0..<40 {
            strangers.append(try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                .connect(host: "127.0.0.1", port: port).get())
        }
        // All but ten had to go. Which ones came first is up to the threads that take them in.
        while strangers.filter(\.isActive).count > 10 { try await Task.sleep(for: .milliseconds(5)) }
        let answer = try await LinkClient(identity: phone)
            .get("/", host: "127.0.0.1", port: port, expecting: mac.fingerprint)
        #expect(answer.status == 200)
        // The phone took the place of one at most.
        let stillThere = strangers.filter(\.isActive).count
        #expect((9...10).contains(stillThere))
        try await server.cutOff()
    }

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// Every real message, damaged in every way that chance finds. Nothing may crash, and whatever is still taken
    /// has to fit into the limits that the app relies on.
    @Test func damagedMessagesAreSurvived() async throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../protocol/examples/valid").standardizedFileURL
        let real = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { try Data(contentsOf: $0) }
        let odd = ["9223372036854775807", "-1", "1e400", "null", "true", "\"\"", "[]", "{}", "NaN", "\u{0}"]
        #expect(real.count > 20)
        var dice = Dice(state: 28)
        for _ in 0..<40_000 {
            guard var bytes = real.randomElement(using: &dice) else { return }
            for _ in 0..<Int.random(in: 1...4, using: &dice) where !bytes.isEmpty {
                let place = Int.random(in: 0..<bytes.count, using: &dice)
                switch Int.random(in: 0..<4, using: &dice) {
                case 0: bytes[place] = UInt8.random(in: .min ... .max, using: &dice)
                case 1: bytes.removeSubrange(place..<min(bytes.count, place + Int.random(in: 1...9, using: &dice)))
                case 2: bytes.insert(contentsOf: Data((odd.randomElement(using: &dice) ?? "").utf8), at: place)
                default: bytes.append(contentsOf: bytes[place...].prefix(40))
                }
            }
            if let offer = FileOffer(json: bytes) { #expect((0...FileOffer.largest).contains(offer.size)) }
            if case .input(_, .move(let across, let down))? = LiveMessage(json: bytes) {
                #expect(abs(across) <= 10_000 && abs(down) <= 10_000)
            }
            if let area = SnipRequest(json: bytes)?.area {
                #expect(CGRect(x: 0, y: 0, width: 1.000001, height: 1.000001).contains(area) && !area.isEmpty)
            }
            if let wanted = DisplayRequest(json: bytes) { #expect(max(wanted.width, wanted.height) <= 8192) }
            _ = (SentText(json: bytes)?.isNearby, PairRequest(json: bytes), RemoteMessage(json: bytes))
            _ = (DeskMessage(json: bytes), UnlockPassword(json: bytes), SoundRequest(json: bytes))
            _ = (PlanDecision(json: bytes), String(bytes: bytes, encoding: .utf8).flatMap(FileReply.init(json:)))
        }
    }

    @Test func aDamagedPictureStreamEnds() async {
        var dice = Dice(state: 7)
        for _ in 0..<2_000 {
            var pieces = (0..<Int.random(in: 1...6, using: &dice)).map { _ in
                ByteBuffer(bytes: (0..<Int.random(in: 0...40, using: &dice)).map { _ in
                    UInt8.random(in: 0...6, using: &dice)
                })
            }[...]
            let feed = ScreenFeed { pieces.popFirst() }
            while let part = await feed.next() { #expect(part.data.count <= 4_194_304) }
        }
    }
}
