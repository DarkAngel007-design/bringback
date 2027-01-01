@testable import AppModel
@testable import Core
import Foundation
import NIOCore
import Testing

private actor Silence: ScreenSource {
    func next() async -> ScreenPart? { nil }
    func close() async {}
}

@MainActor private final class FakeSound: MacSound {
    var hasMicrophone = true
    private(set) var heard = 0
    /// How long macOS needs until it uses the phone.
    var delay = Duration.zero
    private(set) var usesPhone = false
    private(set) var givenBack = 0
    func giveMicrophoneBack() { (usesPhone, givenBack) = (false, givenBack + 1) }

    func system(_ request: SoundRequest) async throws -> any ScreenSource { Silence() }
    func play(_ voice: ScreenFeed) async throws {
        try await Task.sleep(for: delay)
        usesPhone = true
        while await voice.next() != nil { heard += 1 }
    }
}

/// A voice that goes on until it is told to stop.
private final class Speaker: Sendable {
    let isTalking = Locked(true)

    var feed: ScreenFeed {
        ScreenFeed { [isTalking] in
            try await Task.sleep(for: .milliseconds(5))
            return isTalking.with { $0 } ? ScreenPart(kind: .sound, data: Data([1, 0])).bytes : nil
        }
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct SoundModelTests {
    private let sound = FakeSound()

    private func until(_ isRight: () -> Bool) async throws {
        while !isRight() { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func thePhoneIsTheMicrophoneUntilItsVoiceEnds() async throws {
        let model = SoundModel(sound: sound)
        var changes = 0
        model.onMicrophone = { changes += 1 }
        let speaker = Speaker()
        let taking = Task { await model.take(speaker.feed) }
        try await until { self.sound.heard > 3 && changes == 1 }
        #expect(model.hearsPhone)
        speaker.isTalking.with { $0 = false }
        #expect(await taking.value)
        #expect(!model.hearsPhone && changes == 2)
    }

    /// After a lost connection, the phone is back before the old line has ended.
    @Test func onlyTheNewestVoiceCounts() async throws {
        let model = SoundModel(sound: sound)
        let (old, new) = (Speaker(), Speaker())
        let first = Task { await model.take(old.feed) }
        try await until { self.sound.heard > 1 }
        let second = Task { await model.take(new.feed) }
        #expect(await first.value)
        #expect(model.hearsPhone)
        new.isTalking.with { $0 = false }
        #expect(await second.value)
        #expect(!model.hearsPhone)
    }

    /// On 2026-12-29 the owner had to choose the phone twice before it was heard.
    @Test func nobodyIsToldBeforeMacOSUsesThePhone() async throws {
        sound.delay = .milliseconds(600)
        let model = SoundModel(sound: sound)
        var wasUsed: [Bool] = []
        model.onMicrophone = { [sound] in wasUsed.append(sound.usesPhone) }
        let speaker = Speaker()
        let taking = Task { await model.take(speaker.feed) }
        try await until { !wasUsed.isEmpty }
        #expect(wasUsed == [true])
        speaker.isTalking.with { $0 = false }
        #expect(await taking.value)
        #expect(wasUsed == [true, false])
    }

    @Test func anOldLineDoesNotTakeTheMicrophoneFromTheNewOne() async throws {
        let model = SoundModel(sound: sound)
        let (old, new) = (Speaker(), Speaker())
        let first = Task { await model.take(old.feed) }
        try await until { self.sound.heard > 1 }
        let second = Task { await model.take(new.feed) }
        _ = await first.value
        #expect(sound.givenBack == 0 && model.hearsPhone)
        new.isTalking.with { $0 = false }
        _ = await second.value
        #expect(sound.givenBack == 1)
    }

    @Test func withoutTheDriverThereIsNoMicrophone() async throws {
        sound.hasMicrophone = false
        let model = SoundModel(sound: sound)
        #expect(!(await model.take(Speaker().feed)))
        #expect(!model.hearsPhone && sound.heard == 0)
        sound.hasMicrophone = true
        model.look()
        #expect(model.hasMicrophone)
    }

    @Test func sharedExamplesAreUnderstood() throws {
        let folder = URL(filePath: #filePath)
            .deletingLastPathComponent().appending(path: "../../../../protocol/examples").standardized
        let valid = try Data(contentsOf: folder.appending(path: "valid/sound.open.json"))
        #expect(SoundRequest(json: valid) == SoundRequest(isLow: false))
        #expect(SoundRequest(json: try Data(contentsOf: folder.appending(path: "invalid/sound.open.json"))) == nil)
    }
}
