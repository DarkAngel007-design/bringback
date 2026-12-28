import AppModel
import Core
import CoreMedia
import Foundation
import ScreenCaptureKit
import VirtualDisplay

/// Adds a display to this Mac, or takes the main one, and turns what macOS draws there into video for the phone.
///
/// Only that display is recorded. See decision 055.
public final class PhoneScreen: NSObject, ScreenSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public struct Failure: Error {
        let what: String
    }

    /// A picture that macOS made. Nobody changes it any more.
    private struct Picture: @unchecked Sendable {
        let buffer: CVPixelBuffer
    }

    private struct State: Sendable {
        var last: Picture?
        var lastTime = ContinuousClock.now
        var rest: [ScreenPart] = []
    }

    /// The longer side over the internet. Text stays readable, and a new page still arrives in half a second.
    private static let far = 1920.0
    /// H.264 has no level for more than this at sixty pictures a second.
    private static let most = 4096.0 * 2304

    /// It is there for as long as somebody holds on to it.
    private var display: VirtualDisplay?
    private let id: CGDirectDisplayID
    private let encoder: ScreenEncoder
    private let state = Locked(State())
    /// Only the newest picture waits. While the network is slow, the ones in between are skipped.
    private let pictures: AsyncStream<Picture>
    private let add: AsyncStream<Picture>.Continuation
    private var stream: SCStream?
    public private(set) var displays = 1
    private var repeating: Task<Void, Never>?

    @MainActor public static func open(_ request: DisplayRequest, name: String) async throws -> PhoneScreen {
        // Encoders want even sides, and half of it has to be a whole number of points.
        let (width, height) = (request.width / 4 * 4, request.height / 4 * 4)
        guard let display = VirtualDisplay(name: name, width: UInt32(width), height: UInt32(height))
        else { throw Failure(what: "macOS does not add displays any more") }
        // The phone's own size would be more than its slow way over the internet can carry.
        let scale = request.isLow ? min(1, far / Double(max(width, height))) : 1
        let (wide, high) = (Int(Double(width) * scale) / 2 * 2, Int(Double(height) * scale) / 2 * 2)
        let encoder = try ScreenEncoder(width: wide, height: high, isLow: request.isLow)
        let screen = PhoneScreen(display: display, id: display.displayID, encoder: encoder)
        try await screen.start(width: wide, height: high, rate: request.isLow ? 30 : 60)
        return screen
    }

    /// Shows the phone what is on one of this Mac's displays, at most as large as its own screen can show.
    @MainActor public static func main(_ request: DisplayRequest) async throws -> PhoneScreen {
        let display = MacDisplays.id(request.number)
        guard let mode = CGDisplayCopyDisplayMode(display) else { throw Failure(what: "There is no such display") }
        let (width, height) = (Double(mode.pixelWidth), Double(mode.pixelHeight))
        let slow = request.isLow ? far / max(width, height) : 1
        let fits = request.scale(width: width, height: height)
        let scale = min(1, fits, slow, (most / (width * height)).squareRoot())
        let (wide, high) = (Int(width * scale) / 2 * 2, Int(height * scale) / 2 * 2)
        let screen = PhoneScreen(
            display: nil, id: display, encoder: try ScreenEncoder(width: wide, height: high, isLow: request.isLow)
        )
        screen.displays = MacDisplays.all.count
        let rate: Int32 = request.isLow ? 30 : 60
        try await screen.start(width: wide, height: high, rate: rate, hidesPointer: request.hidesPointer)
        return screen
    }

    private init(display: VirtualDisplay?, id: CGDirectDisplayID, encoder: ScreenEncoder) {
        self.display = display
        self.id = id
        self.encoder = encoder
        (pictures, add) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    @MainActor private func start(width: Int, height: Int, rate: Int32, hidesPointer: Bool = false) async throws {
        let source = try await Self.find(id)
        // If it is not there, everything is only smaller.
        if display?.makeSharp() == true { try await Task.sleep(for: .milliseconds(300)) }
        let configuration = SCStreamConfiguration()
        (configuration.width, configuration.height) = (width, height)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: rate)
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.queueDepth = 5
        configuration.showsCursor = !hidesPointer
        let left = Self.leftOut
        let filter = SCContentFilter(display: source, excludingWindows: try await Self.windows(left))
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "second-screen"))
        try await stream.startCapture()
        self.stream = stream
        Self.open.add(self)
        // It may have changed while macOS was getting ready.
        if Self.leftOut != left { try await leaveOut(Self.leftOut) }
        repeating = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.repeatLast()
            }
        }
    }

    /// Windows of this app that no phone gets to see, although they cover this Mac's displays.
    @MainActor private(set) static var leftOut: Set<CGWindowID> = []
    @MainActor private static let open = NSHashTable<PhoneScreen>.weakObjects()

    /// Returns once no picture shows these windows any more. Everything else stays in it. With `isSure`, it also
    /// throws if nobody is looking and macOS could not leave them out. Every new picture leaves them out or fails.
    @MainActor public static func leaveOut(_ windows: Set<CGWindowID>, isSure: Bool = true) async throws {
        leftOut = windows
        if isSure { _ = try await Self.windows(windows) }
        for screen in open.allObjects { try await screen.leaveOut(windows) }
    }

    @MainActor private func leaveOut(_ windows: Set<CGWindowID>) async throws {
        guard let stream else { return }
        let hidden = try await Self.windows(windows)
        let filter = SCContentFilter(display: try await Self.find(id), excludingWindows: hidden)
        try await stream.updateContentFilter(filter)
    }

    /// macOS takes a moment to take in a new window.
    static func windows(_ ids: Set<CGWindowID>) async throws -> [SCWindow] {
        guard !ids.isEmpty else { return [] }
        for _ in 0..<20 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let found = content.windows.filter { ids.contains($0.windowID) }
            if found.count == ids.count { return found }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure(what: "The windows to leave out did not appear")
    }

    /// macOS takes a moment to take in a new display.
    static func find(_ id: CGDirectDisplayID) async throws -> SCDisplay {
        for _ in 0..<30 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            if let found = content.displays.first(where: { $0.displayID == id }) { return found }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw Failure(what: "The new display did not appear")
    }

    /// macOS sends nothing while nothing changes. The phone still wants to hear that we are here, and
    /// a still picture gets sharper.
    private func repeatLast() {
        let last = state.with { state in
            ContinuousClock.now - state.lastTime > .milliseconds(450) ? state.last : nil
        }
        if let last { add.yield(last) }
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        // Without a new picture there is no buffer.
        guard type == .screen, let buffer = sample.imageBuffer else { return }
        let picture = Picture(buffer: buffer)
        state.with { state in
            state.last = picture
            state.lastTime = .now
        }
        add.yield(picture)
    }

    /// macOS stopped it, for example because the person took the permission back.
    public func stream(_ stream: SCStream, didStopWithError error: any Error) { add.finish() }

    public func next() async -> ScreenPart? {
        if let part = state.with({ $0.rest.isEmpty ? nil : $0.rest.removeFirst() }) { return part }
        for await picture in pictures {
            // Seldom, the encoder has nothing for a picture. Then the next one counts.
            guard var parts = await encoder.encode(picture.buffer), !parts.isEmpty else { continue }
            let first = parts.removeFirst()
            state.with { [parts] in $0.rest = parts }
            return first
        }
        return nil
    }

    public func close() async {
        repeating?.cancel()
        add.finish()
        try? await stream?.stopCapture()
        stream = nil
        display = nil
        state.with { $0.last = nil }
    }
}
