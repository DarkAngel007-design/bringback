import Core
import Foundation
import SecondScreen

/// Gives the phone something to hear, and listens to its voice.
actor Sounds {
    private var wanted = "off"
    private var hears = 0
    private var loudest = 0
    private var isLow = false
    private var closed = 0

    var seen: [String: Int] { ["hears": hears, "loudest": loudest, "low": isLow ? 1 : 0, "closed": closed] }

    /// "fake" is a tone, "real" what this Mac plays, "voice" only takes the phone's voice, and "off" refuses both.
    func want(_ wanted: String) { (self.wanted, hears, loudest) = (wanted, 0, 0) }

    func give(_ request: SoundRequest) async -> (any ScreenSource)? {
        isLow = request.isLow
        switch wanted {
        case "fake": return Tone(request) { await self.count() }
        case "real": return try? await SystemSound.open(request)
        default: return nil
        }
    }

    func take(_ feed: ScreenFeed) async -> Bool {
        guard wanted != "off" else { return false }
        while let part = await feed.next() {
            guard part.kind == .sound else { continue }
            hears += part.data.count / 2
            part.data.withUnsafeBytes { bytes in
                for index in 0..<bytes.count / 2 {
                    loudest = max(loudest, abs(Int(bytes.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))))
                }
            }
        }
        return true
    }

    private func count() { closed += 1 }
}

/// A tone, in pieces of 20 milliseconds.
private actor Tone: ScreenSource {
    private let request: SoundRequest
    private let onClose: @Sendable () async -> Void
    private var time = 0
    private var isClosed = false

    init(_ request: SoundRequest, onClose: @escaping @Sendable () async -> Void) {
        (self.request, self.onClose) = (request, onClose)
    }

    func next() async -> ScreenPart? {
        try? await Task.sleep(for: .milliseconds(20))
        guard !isClosed else { return nil }
        var samples: [Int16] = []
        for _ in 0..<request.rate / 50 {
            let value = Int16(sin(Double(time) * 2 * .pi * 440 / Double(request.rate)) * 8_000)
            samples += Array(repeating: value, count: request.channels)
            time += 1
        }
        return ScreenPart(kind: .sound, data: samples.withUnsafeBytes { Data($0) })
    }

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        await onClose()
    }
}
