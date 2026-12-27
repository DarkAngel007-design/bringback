import AppModel
@preconcurrency import AVFoundation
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
        // Lets only speech through. Without it, macOS heard a "Yeah" in a silent room, and it saves power.
        let gate = SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: false)
        let modules: [any SpeechModule] = [gate, words]
        // Apple's speech model comes from Apple, once, if this Mac does not have it yet.
        try await AssetInventory.assetInstallationRequest(supporting: modules)?.downloadAndInstall()
        _ = try? await AssetInventory.reserve(locale: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            throw Trouble.languageMissing
        }
        let analyzer = SpeechAnalyzer(modules: modules)
        let sound = try open(format)
        try await withTaskCancellationHandler {
            async let analysis: Void = {
                _ = try await analyzer.analyzeSequence(sound)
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
    private static var device: AVCaptureDevice? {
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
