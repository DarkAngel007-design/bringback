import AppModel
@preconcurrency import AVFoundation
import SecondScreen
import Speech

/// Understands speech with what is built into macOS 26. No sound leaves this Mac, and none is saved.
struct MacEars: Ears {
    var isAvailable: Bool {
        if #available(macOS 26, *) { SpeechTranscriber.isAvailable } else { false }
    }

    func askForMicrophone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    func listen() -> AsyncThrowingStream<Heard, any Error> {
        AsyncThrowingStream { heard in
            guard #available(macOS 26, *) else { return heard.finish() }
            let work = Task {
                do {
                    try await SpeechReader.read(from: { try Microphone.sound(in: $0) }, heard: { heard.yield($0) })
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
        from open: @Sendable (AVAudioFormat) throws -> AsyncStream<AnalyzerInput>, heard: @Sendable (Heard) -> Void
    ) async throws {
        guard let locale = await language else { throw Trouble.languageMissing }
        let words = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: []
        )
        let modules: [any SpeechModule] = [words]
        // Apple's speech model comes from Apple, once, if this Mac does not have it yet.
        try await AssetInventory.assetInstallationRequest(supporting: modules)?.downloadAndInstall()
        _ = try? await AssetInventory.reserve(locale: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            throw Trouble.languageMissing
        }
        // Ready before the first word, and not only once somebody talks.
        let analyzer = SpeechAnalyzer(
            modules: modules, options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
        try await analyzer.prepareToAnalyze(in: format)
        let sound = try open(format)
        try await withTaskCancellationHandler {
            let (speech, add) = AsyncStream<AnalyzerInput>.makeStream()
            // Not `analyzeSequence`, which works out the end of a sentence only once the next one begins.
            try await analyzer.start(inputSequence: speech)
            async let analysis: Void = {
                await pass(sound, to: add, of: analyzer)
                // Otherwise the words below would never end.
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            }()
            for try await result in words.results {
                heard(Heard(String(result.text.characters), isFinal: result.isFinal))
            }
            try await analysis
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    /// Only speech, without the silence in between. After each sentence, it is worked out right away.
    private static func pass(
        _ sound: AsyncStream<AnalyzerInput>, to speech: AsyncStream<AnalyzerInput>.Continuation,
        of analyzer: SpeechAnalyzer
    ) async {
        var gate = SpeechGate()
        var kept: [AnalyzerInput] = []
        var length = 0.0
        // How much the recogniser has got.
        var given: AVAudioFramePosition = 0
        func give(_ piece: AnalyzerInput) {
            given += AVAudioFramePosition(piece.buffer.frameLength)
            speech.yield(piece)
        }
        for await piece in sound {
            let seconds = Double(piece.buffer.frameLength) / piece.buffer.format.sampleRate
            let decision = gate.hear(piece.buffer.loudness, seconds: seconds)
            if decision == .hold {
                kept.append(piece)
                length += seconds
                while length > SpeechGate.lead, let first = kept.first {
                    length -= Double(first.buffer.frameLength) / first.buffer.format.sampleRate
                    kept.removeFirst()
                }
                continue
            }
            if decision == .begin {
                kept.forEach(give)
                (kept, length) = ([], 0)
            }
            give(piece)
            // Not awaited, because the next words may come already. If it fails, they arrive a little later.
            if decision == .end {
                // Not to the very end: it then waited for more sound, because it had not yet taken in the last piece.
                // What is left out is silence.
                let rate = piece.buffer.format.sampleRate
                let end = CMTime(value: given - AVAudioFramePosition(rate * 0.12), timescale: CMTimeScale(rate))
                Task { try? await analyzer.finalize(through: end) }
            }
        }
        speech.finish()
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

private extension AVAudioPCMBuffer {
    /// From 0 to 1, for sound in whole numbers, which is what the recogniser wants.
    var loudness: Float {
        guard let samples = int16ChannelData?[0], frameLength > 0 else { return 0 }
        let sum = (0..<Int(frameLength)).reduce(Float(0)) { $0 + Float(samples[$1]) * Float(samples[$1]) }
        return (sum / Float(frameLength)).squareRoot() / 32_768
    }
}
