import AppModel
@preconcurrency import AVFoundation
import SecondScreen
import os
import Speech

/// Understands speech with what is built into macOS 26. No sound leaves this Mac, and none is saved.
struct MacEars: Ears {
    /// Counts the requests that are over.
    private let over = OSAllocatedUnfairLock(initialState: 0)

    var isAvailable: Bool {
        if #available(macOS 26, *) { SpeechTranscriber.isAvailable } else { false }
    }

    func requestIsOver() { over.withLock { $0 += 1 } }

    func askForMicrophone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    func listen() -> AsyncThrowingStream<Heard, any Error> {
        AsyncThrowingStream { heard in
            guard #available(macOS 26, *) else { return heard.finish() }
            let work = Task { [over] in
                do {
                    try await SpeechReader.read(
                        from: { try Microphone.sound(in: $0) }, over: { over.withLock { $0 } },
                        heard: { heard.yield($0) }
                    )
                    heard.finish()
                } catch {
                    heard.finish(throwing: error)
                }
            }
            heard.onTermination = { _ in work.cancel() }
        }
    }
}

@available(macOS 26, *)
enum SpeechReader {
    enum Trouble: Error { case languageMissing }

    /// Goes on until the sound ends or the task is cancelled.
    static func read(
        from open: @Sendable (AVAudioFormat) throws -> AsyncStream<AnalyzerInput>,
        over: @Sendable () -> Int, heard: @escaping @Sendable (Heard) -> Void
    ) async throws {
        guard let locale = await language else { throw Trouble.languageMissing }
        let first = transcriber(for: locale)
        // Apple's speech model comes from Apple, once, if this Mac does not have it yet.
        try await AssetInventory.assetInstallationRequest(supporting: [first])?.downloadAndInstall()
        _ = try? await AssetInventory.reserve(locale: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [first]) else {
            throw Trouble.languageMissing
        }
        // The first time takes longer, so it should not be the one that somebody waits for.
        if let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600) {
            silence.frameLength = 1600
            _ = try? await words(in: [AnalyzerInput(buffer: silence)], locale: locale)
        }
        let sound = try open(format)
        let reader = Reader(heard: heard) { try await words(in: $0, locale: locale) }
        var utterance = Utterance()
        var memory = Memory()
        var ended = over()
        for await piece in sound {
            try Task.checkCancellation()
            if over() != ended {
                ended = over()
                utterance.close()
            }
            if await reader.isCalled(utterance.number) { utterance.isCalled = true }
            let step = utterance.hear(piece.buffer.loudness, seconds: piece.seconds)
            memory.take(piece, step)
            await reader.read(step.read, memory.parts, of: utterance.number)
        }
        await reader.finish()
    }

    /// All of the sound in one piece. Eight seconds of it take less than a tenth of a second.
    private static func words(in sound: [AnalyzerInput], locale: Locale) async throws -> String {
        let transcriber = transcriber(for: locale)
        let analyzer = SpeechAnalyzer(
            modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
        let context = AnalysisContext()
        context.contextualStrings[.general] = ["Hey Bringback", "Hey Bring Back", "Dia", "in Dia"]
        try? await analyzer.setContext(context)
        let (stream, add) = AsyncStream<AnalyzerInput>.makeStream()
        sound.forEach { add.yield($0) }
        add.finish()
        async let text = transcriber.results.reduce(into: "") { $0 += String($1.text.characters) }
        try await analyzer.start(inputSequence: stream)
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func transcriber(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
    }

    /// The language of this Mac if it is English, because the name is. It knows several accents.
    private static var language: Locale? {
        get async {
            let isEnglish = Locale.current.language.languageCode == .english
            let wanted = isEnglish ? Locale.current : Locale(identifier: "en_US")
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) { return locale }
            return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US"))
        }
    }
}

/// The sound of the request that is being said.
@available(macOS 26, *)
private struct Memory {
    private(set) var parts: [AnalyzerInput] = []
    /// The silence before it, because the first letter is always quiet.
    private var before: [AnalyzerInput] = []

    mutating func take(_ piece: AnalyzerInput, _ step: Utterance.Step) {
        guard step.isPart else {
            before = (before + [piece]).last(seconds: SpeechGate.lead)
            return
        }
        if step.isNew { parts = step.keepsTail ? parts.last(seconds: Utterance.tail) : [] }
        parts += before + [piece]
        before = []
    }
}

/// Turns sound into words, one after the other, and hands on what is new.
@available(macOS 26, *)
private actor Reader {
    private let heard: @Sendable (Heard) -> Void
    private let words: @Sendable ([AnalyzerInput]) async throws -> String
    private var called: Int?
    private var last = ""
    private var running = 0
    private var reading: Task<Void, Never>?

    init(
        heard: @escaping @Sendable (Heard) -> Void,
        words: @escaping @Sendable ([AnalyzerInput]) async throws -> String
    ) {
        self.heard = heard
        self.words = words
    }

    /// Whether the name was in the speech with this number.
    func isCalled(_ number: Int) -> Bool { called == number }

    /// While somebody talks, one that is still busy is enough. A pause always counts.
    func read(_ read: Utterance.Read, _ parts: [AnalyzerInput], of number: Int) {
        guard read == .pause || read == .soFar && running == 0 else { return }
        running += 1
        reading = Task { [last = reading] in
            await last?.value
            // What cannot be read now is read again with the next words.
            if let text = try? await words(parts), !text.isEmpty { tell(text, of: number, isPause: read == .pause) }
            running -= 1
        }
    }

    func finish() async { await reading?.value }

    private func tell(_ text: String, of number: Int, isPause: Bool) {
        if WakeName.isCall(text) { called = number }
        defer { last = "\(number) \(text)" }
        // The same words again are no news, unless the person has paused now.
        guard isPause || last != "\(number) \(text)" else { return }
        // It ends every reading with a full stop, also in the middle of a sentence.
        let shown = isPause ? text : text.trimmingCharacters(in: .punctuationCharacters)
        heard(Heard(shown, isFinal: isPause, part: number))
    }
}

/// Sound from the microphone, in small pieces. It is on until the stream is dropped.
@available(macOS 26, *)
private final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Trouble: Error { case noMicrophone }

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "microphone")
    private let format: AVAudioFormat
    private let sound: AsyncStream<AnalyzerInput>.Continuation
    private var watch: (any NSObjectProtocol)?

    static func sound(in format: AVAudioFormat) throws -> AsyncStream<AnalyzerInput> {
        let (stream, sound) = AsyncStream<AnalyzerInput>.makeStream()
        let microphone = Microphone(format: format, sound: sound)
        try microphone.start()
        sound.onTermination = { _ in microphone.stop() }
        return stream
    }

    private init(format: AVAudioFormat, sound: AsyncStream<AnalyzerInput>.Continuation) {
        self.format = format
        self.sound = sound
    }

    /// The Mac's own microphone if there is one. The one in Bluetooth headphones makes music sound bad while it is on.
    /// While the person speaks into the phone, that one counts.
    private static var device: AVCaptureDevice? {
        if let chosen = AVCaptureDevice.default(for: .audio), chosen.uniqueID == PhoneMicrophone.uid { return chosen }
        let all = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone], mediaType: .audio, position: .unspecified
        )
        let builtIn = Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn)
        return all.devices.first { $0.transportType == builtIn } ?? AVCaptureDevice.default(for: .audio)
    }

    private func start() throws {
        guard let device = Self.device else { throw Trouble.noMicrophone }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = format.settings
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Trouble.noMicrophone }
        session.addInput(input)
        session.addOutput(output)
        // It was unplugged, or macOS took it away. Whoever listens tries again.
        watch = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
        ) { [sound] _ in sound.finish() }
        queue.async { [session] in session.startRunning() }
    }

    private func stop() {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        queue.async { [session] in session.stopRunning() }
    }

    func captureOutput(_: AVCaptureOutput, didOutput sample: CMSampleBuffer, from _: AVCaptureConnection) {
        let count = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
        buffer.frameLength = count
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList
        )
        if status == noErr { sound.yield(AnalyzerInput(buffer: buffer)) }
    }
}

@available(macOS 26, *)
private extension AnalyzerInput {
    var seconds: Double { Double(buffer.frameLength) / buffer.format.sampleRate }
}

@available(macOS 26, *)
private extension [AnalyzerInput] {
    func last(seconds: Double) -> [AnalyzerInput] {
        var left = seconds
        return Array(reversed().prefix { piece in
            left -= piece.seconds
            return left > 0
        }.reversed())
    }
}

private extension AVAudioPCMBuffer {
    /// From 0 to 1, for sound in whole numbers, which is what the recogniser wants.
    var loudness: Float {
        guard let samples = int16ChannelData?[0], frameLength > 0 else { return 0 }
        let sum = (0..<Int(frameLength)).reduce(Float(0)) { $0 + Float(samples[$1]) * Float(samples[$1]) }
        return (sum / Float(frameLength)).squareRoot() / 32_768
    }
}
