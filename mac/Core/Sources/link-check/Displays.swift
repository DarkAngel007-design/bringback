import Core
import Foundation
import SecondScreen

/// Gives the phone something to show.
actor Displays {
    private var wanted = "off"
    private var request: DisplayRequest?
    private var closed = 0
    private var given: (any ScreenSource)?

    var seen: [String: Int] {
        ["width": request?.width ?? 0, "height": request?.height ?? 0, "low": request?.isLow == true ? 1 : 0,
         "number": request?.number ?? 0, "hides": request?.hidesPointer == true ? 1 : 0,
         "closed": closed]
    }

    var isReal: Bool { wanted == "main" }

    func want(_ wanted: String) async {
        self.wanted = wanted
        if wanted == "off" { await given?.close() }
    }

    func give(_ request: DisplayRequest) async -> (any ScreenSource)? {
        guard wanted != "off" else { return nil }
        self.request = request
        do {
            given = switch wanted {
            case "real": try await PhoneScreen.open(request, name: "Test phone")
            case "main": try await PhoneScreen.main(request)
            default: FakeDisplay { await self.count() }
            }
        } catch {
            FileHandle.standardError.write(Data("No display: \(error)\n".utf8))
            given = nil
        }
        return given
    }

    private func count() { closed += 1 }
}

/// The settings, one picture, and then only signs of life.
private actor FakeDisplay: ScreenSource {
    private var parts = [
        ScreenPart(kind: .setup, data: Data([1, 2, 3])), ScreenPart(kind: .key, data: Data(count: 200_000))
    ]
    private var isClosed = false
    nonisolated let displays = 2
    private let onClose: @Sendable () async -> Void

    init(onClose: @escaping @Sendable () async -> Void) { self.onClose = onClose }

    func next() async -> ScreenPart? {
        if !parts.isEmpty { return parts.removeFirst() }
        try? await Task.sleep(for: .milliseconds(20))
        return isClosed ? nil : ScreenPart(kind: .alive)
    }

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        await onClose()
    }
}
