import Core
import Foundation
import Observation
import os

/// Files on their way in from the phone, and the ones that just arrived.
@MainActor @Observable
public final class ReceiveModel {
    public enum Headline: Equatable, Sendable {
        case receiving(name: String, progress: Double, more: Int)
        case received([URL])
        /// Files cannot be saved. The phone is refused until this is solved.
        case problem(Notice)
    }

    private struct Arriving {
        let id: String
        let name: String
        var progress: Double
    }

    /// The latest files, newest first, for the menu bar panel.
    public private(set) var recent: [URL] = []

    private var arriving: [Arriving] = []
    private var justArrived: [URL] = []
    private var problem: Notice?
    private var isHeld = false

    private let folder: URL
    private let network: NetworkAccess
    private let announcer: any MacAnnouncer
    private let live: LivePhone?
    private let bindTo: String
    private let linger: Duration
    private let logger = Logger(subsystem: AppInfo.name, category: "receiving")
    private var server: LinkServer?
    private var announcement: AnyObject?
    private var hiding: Task<Void, Never>?
    private var change: Task<Void, Never>?

    /// Where files go: a folder of our own in Downloads.
    public static var downloads: URL {
        URL.downloadsDirectory.appending(path: AppInfo.name, directoryHint: .isDirectory)
    }

    /// Called once for each file that has arrived.
    public var onSaved: (@MainActor (URL) -> Void)?
    /// Decides whether the phone may control this Mac.
    public var remote: RemoteGate?
    /// Shows the agent's job to the phone.
    public var jobs: JobDesk?
    /// Says which phone is in use.
    public var turns: PhoneTurns?
    /// Shows the phone's screen.
    public var screen: ScreenModel?
    /// Makes the phone a display of this Mac.
    public var display: DisplayModel?
    /// Decides whether the phone may see and control this Mac.
    public var control: RemoteGate?
    /// Knows the open apps and their menus.
    public var desk: PictureDesk.Desk?
    /// Types at the lock screen of this Mac.
    public var unlock: PictureDesk.Unlock?
    /// The phone as this Mac's speaker and microphone.
    public var sound: SoundModel?
    /// Makes the picture of the main display.
    public var giveScreen: (@MainActor @Sendable (DisplayRequest) async -> (any ScreenSource)?)?
    /// Told at which port this Mac listens, and nil when it stops.
    public var onPort: (@MainActor (Int?) -> Void)?
    /// Gets text that the phone sends to the clipboard.
    public var onText: (@MainActor @Sendable (SentText) -> Void)?

    /// `live` is where the phone's open line goes. `linger` is how long an arrived file stays at the notch.
    public init(
        network: NetworkAccess,
        live: LivePhone? = nil,
        folder: URL = ReceiveModel.downloads,
        announcer: any MacAnnouncer = BonjourAnnouncer(),
        bindTo: String = "0.0.0.0",
        linger: Duration = .seconds(10)
    ) {
        self.network = network
        self.live = live
        self.folder = folder
        self.announcer = announcer
        self.bindTo = bindTo
        self.linger = linger
    }

    public var headline: Headline? {
        if let problem { return .problem(problem) }
        if let first = arriving.first {
            return .receiving(name: first.name, progress: first.progress, more: arriving.count - 1)
        }
        return justArrived.isEmpty ? nil : .received(justArrived)
    }

    /// Listens for the saved phones, or stops. Call when a phone was paired or removed, or when another is in use.
    public func phoneChanged(_ pair: (mac: DeviceIdentity, phone: PairedPhone)?, trust: @escaping TrustCheck) {
        let earlier = change
        change = Task {
            // One change at a time, so that two servers never run at once.
            await earlier?.value
            if pair != nil, let server {
                // It goes on at the same port, so the phones are back at once.
                arriving = []
                return await server.hangUpAll()
            }
            await stop()
            if let pair { await start(as: pair.mac, trust: trust) }
        }
    }

    /// While the person points at the files, they stay. Afterwards the wait starts again.
    public func hold(_ isHeld: Bool) {
        guard !justArrived.isEmpty, isHeld != self.isHeld else { return }
        self.isHeld = isHeld
        if isHeld { hiding?.cancel() } else { hideLater() }
    }

    private func hideLater() {
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: linger)
            if !Task.isCancelled { justArrived = [] }
        }
    }

    /// The person has seen the files or the problem.
    public func dismiss() {
        hiding?.cancel()
        isHeld = false
        justArrived = []
        problem = nil
    }

    private func start(as mac: DeviceIdentity, trust: @escaping TrustCheck) async {
        do {
            let log: @Sendable (String) -> Void = { [logger] in logger.info("\($0)") }
            let (reports, send) = AsyncStream<FileReceiver.Report>.makeStream()
            // The first time, macOS asks about the Downloads folder here. That must not block the interface.
            let receiver = try await Task.detached { [folder] in
                try FileReceiver(folder: folder, log: log, report: { send.yield($0) })
            }.value
            let server = LinkServer(
                identity: mac, receiver: receiver, live: live,
                takeText: { [weak self] text in await self?.take(text) },
                remote: remote, jobs: jobs,
                pictures: PictureDesk(
                    takeScreen: { [screen] feed in await screen?.show(feed) ?? false },
                    giveDisplay: { [display] request in await display?.open(request) },
                    control: control, giveScreen: giveScreen, desk: desk, unlock: unlock,
                    giveSound: { [sound] in await sound?.give($0) },
                    takeVoice: { [sound] in await sound?.take($0) ?? false }
                ),
                turns: turns, log: log, isTrusted: trust
            )
            let port = try await server.start(host: bindTo)
            self.server = server
            onPort?(port)
            problem = nil
            Task { for await report in reports { show(report) } }
            network.whenExplained { [weak self] in self?.announce(mac.fingerprint, port: port, from: server) }
        } catch {
            logger.error("Could not start receiving: \(error)")
            problem = Notice(
                title: "Files from your phone can't be saved",
                nextStep: "Allow \(AppInfo.name) to use the Downloads folder in System Settings, under Privacy & "
                    + "Security, Files & Folders. Then open \(AppInfo.name) again."
            )
        }
    }

    private func take(_ text: SentText) { onText?(text) }

    private func announce(_ mac: Fingerprint, port: Int, from server: LinkServer) {
        // The phone may have been removed while the explanation was on screen.
        guard self.server === server else { return }
        announcement = announcer.announce(mac, port: port) { [weak self] isAllowed in
            Task { @MainActor in self?.network.isBlocked = !isAllowed }
        }
    }

    private func stop() async {
        announcement = nil
        arriving = []
        onPort?(nil)
        do {
            try await server?.cutOff()
        } catch {
            logger.error("Could not stop receiving: \(error)")
        }
        server = nil
    }

    private func show(_ report: FileReceiver.Report) {
        switch report {
        case .arriving(let id, let name, let progress):
            if let index = arriving.firstIndex(where: { $0.id == id }) {
                arriving[index].progress = progress
            } else {
                arriving.append(Arriving(id: id, name: name, progress: progress))
            }
        case .stopped(let id):
            arriving.removeAll { $0.id == id }
        case .saved(let id, let url):
            arriving.removeAll { $0.id == id }
            justArrived.append(url)
            onSaved?(url)
            recent = Array(([url] + recent).prefix(5))
            if !isHeld { hideLater() }
        }
    }
}
