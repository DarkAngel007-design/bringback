import Anywhere
import AppModel
import Core
import SecondScreen
import os
import SwiftUI

@main
struct BringbackApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Settings {
            BrainSettings {
                delegate.voice.dismiss()
                delegate.jobs.cancel()
                await delegate.agent.reloadConfiguration()
            }
        }
        // The first one opens with the app. Closing it leaves the notch and the menu bar.
        Window(AppInfo.name, id: "main") {
            LibraryWindow(models: delegate.windowModels)
        }
        .defaultSize(width: 1100, height: 680)
        .windowResizability(.contentMinSize)
        .commands { LibraryCommands(models: delegate.windowModels) }
        MenuBarExtra {
            PanelView(
                pairing: delegate.pairing, sending: delegate.sending, receiving: delegate.receiving,
                presence: delegate.presence, network: delegate.network, clip: delegate.clip,
                remote: delegate.remote, anywhere: delegate.anywhere, screen: delegate.screen,
                display: delegate.display, control: delegate.control, savedPhones: delegate.savedPhones,
                guarding: delegate.guarding, voice: delegate.voice, sound: delegate.sound, share: delegate.share
            )
        } label: {
            Image("MenuBar")
                .accessibilityLabel(AppInfo.name)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let pairing: PairingModel
    let sending: SendModel
    let receiving: ReceiveModel
    let presence: PresenceModel
    let network = NetworkAccess()
    let agent: AgentService
    let jobs: JobModel
    let clip: ClipModel
    let library: LibraryModel
    let remote: RemoteModel
    let anywhere: AnywhereModel
    let screen: ScreenModel
    let display: DisplayModel
    let control: ControlModel
    let savedPhones: SavedPhones
    let guarding: GuardModel
    let voice: VoiceModel
    let sound = SoundModel(sound: RealMacSound())
    let share = NotchShare()
    private lazy var finderService = FinderService(sending: sending)
    private let turns: PhoneTurns
    private let macDesk = MacDesk()
    private let unlocking = UnlockModel(screen: RealMacLock())
    private let curtain = CurtainModel(curtain: BlackCurtain(), screen: RealMacLock())
    private let screenWindow: ScreenWindow
    private var notch: NotchController?
    private var slide: SlideWindow?
    private var shortcut: SendShortcut?
    private var lockWatch: LockWatch?

    private nonisolated static let logger = Logger(subsystem: AppInfo.name, category: "agent")

    /// Debug builds run the agent straight from this repository. Release builds have none yet.
    private static var agentProgram: AgentService.Program? {
        if let folder = Bundle.main.resourceURL?.appending(path: "Planner"),
           FileManager.default.isExecutableFile(atPath: folder.appending(path: "python/bin/python3").path) {
            return .init(
                executable: folder.appending(path: "python/bin/python3"), arguments: ["-B", "-m", "agent.service"],
                folder: folder
            )
        }
        guard let folder = Bundle.main.object(forInfoDictionaryKey: "BringbackAgentFolder") as? String,
              !folder.isEmpty
        else { return nil }
        return .inRepository(URL(filePath: folder, directoryHint: .isDirectory).standardizedFileURL)
    }

    override init() {
        let secrets = SecretVault()
        let pairing = PairingModel(store: secrets)
        self.pairing = pairing
        let live = LivePhone()
        sending = SendModel(pair: { pairing.pair }, network: network, finder: LiveFinder(live: live))
        receiving = ReceiveModel(network: network, live: live)
        presence = PresenceModel(live: live, pair: { pairing.pair }, phoneLeft: { pairing.phoneInUseLeft() })
        let clip = ClipModel(
            clipboard: MacClipboard(), live: live, pair: { pairing.pair }, open: { NSWorkspace.shared.open($0) }
        )
        self.clip = clip
        receiving.onText = { Self.take($0, clip) }
        let library = LibraryModel(file: LibraryModel.file)
        self.library = library
        receiving.onSaved = { library.add($0, .received) }
        receiving.onRequest = { SharedMedia.handle($0, action: $1) }
        clip.onText = { library.add($0, $1) }
        let remote = RemoteModel(store: secrets, controls: RealMacControls(), phone: { pairing.phone })
        self.remote = remote
        receiving.remote = remote.gate
        let screen = ScreenModel(live: live)
        self.screen = screen
        receiving.screen = screen
        screenWindow = ScreenWindow(screen: screen) { pairing.phone?.name }
        let display = Self.makeDisplay(live: live, pairing: pairing)
        self.display = display
        receiving.display = display
        control = Self.makeControl(live: live, pairing: pairing, secrets: secrets, unlocking, curtain)
        Self.sendSnips(of: control, with: sending, library: library)
        Self.open(receiving, to: control, desk: macDesk, unlocking: unlocking, curtain: curtain)
        guarding = Self.makeGuard(live: live, pairing: pairing, remote: remote, control: control)
        let agent = AgentService(
            program: Self.agentProgram, environment: BrainConfig.environment, log: { Self.logger.info("\($0)") }
        )
        self.agent = agent
        voice = Self.makeVoice(agent: agent, clip: clip, sending: sending)
        let jobs = JobModel(agent: agent) { (BrainConfig.model(BrainConfig.provider), BrainConfig.provider != "local") }
        self.jobs = jobs
        let desk = JobDesk(gate: remote.gate, live: live) { await jobs.decide($0, isApproved: $1) }
        receiving.jobs = desk
        jobs.onNews = { news in Task { await desk.show(news) } }
        let turns = PhoneTurns(current: pairing.inUse)
        self.turns = turns
        receiving.turns = turns
        let anywhere = AnywhereModel(tunnel: IrohTunnel(), live: live, turns: turns, store: secrets) { pairing.saved }
        self.anywhere = anywhere
        savedPhones = SavedPhones(turns: turns, pairing: pairing) { anywhere.heard($0, from: $1) }
        receiving.onPort = { anywhere.serverChanged(to: $0) }
        pairing.onPaired = { anywhere.paired(isAllowed: $0) }
        Self.tell(desk, about: live)
    }

    /// What the phone may ask for once its person has opened the control of this Mac.
    private static func open(
        _ receiving: ReceiveModel, to control: ControlModel, desk: MacDesk, unlocking: UnlockModel,
        curtain: CurtainModel
    ) {
        receiving.control = control.remote.gate
        receiving.giveScreen = { await control.screen($0) }
        receiving.snip = { await control.snip($0) }
        receiving.unlock = { password in await curtain.unlocking { await unlocking.unlock(password) } }
        receiving.desk = { try await desk.answer($0) }
    }

    /// A picture of the screen is for the phone, and nothing of it stays here. Other files go into the history.
    private static func sendSnips(of control: ControlModel, with sending: SendModel, library: LibraryModel) {
        let snips = SnipFiles()
        snips.removeAll()
        control.onSnip = { sending.add([try snips.keep(try await MacSnip.take($0))]) }
        sending.onSent = { if !snips.remove($0) { library.add($0, .sent) } }
    }

    private static func makeVoice(agent: AgentService, clip: ClipModel, sending: SendModel) -> VoiceModel {
        let hands = MacHands(
            calendarToPhone: { await clip.send($0) }, textToPhone: { await clip.send($0) },
            fileToPhone: { sending.add([$0]) }
        )
        return VoiceModel(ears: MacEars(), hands: hands, agent: agent)
    }

    private static func makeGuard(
        live: LivePhone, pairing: PairingModel, remote: RemoteModel, control: ControlModel
    ) -> GuardModel {
        let senses = RealMacSenses { control.remote.isOpen }
        let model = GuardModel(senses: senses, live: live) { pairing.pair }
        remote.watch = { model.fromPhone($0) }
        return model
    }

    private static func makeControl(
        live: LivePhone, pairing: PairingModel, secrets: SecretVault, _ unlocking: UnlockModel,
        _ curtain: CurtainModel
    ) -> ControlModel {
        let pointer = MacPointer()
        let remote = RemoteModel(
            store: secrets, purpose: .control, controls: RealMacControls(), phone: { pairing.phone }
        )
        remote.onClosed = {
            unlocking.phoneLeft()
            curtain.phoneLeft()
        }
        remote.onKeepUnlocked = {
            unlocking.keepUnlocked()
            curtain.keepUnlocked()
        }
        remote.curtain = { wanted in
            switch wanted {
            case true: return await curtain.draw()
            case false: curtain.lift()
            case nil: break
            }
            return curtain.isDrawn
        }
        // Both questions of macOS come while the person is here, and not once they are away.
        remote.onAllowed = {
            _ = pointer.isAllowed(asks: true)
            if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        }
        return ControlModel(
            remote: remote, live: live, input: pointer, screen: DisplayModel.Hooks(
                mayRecord: { CGPreflightScreenCaptureAccess() }, make: { try await PhoneScreen.main($0) }
            )
        ) { pairing.phone }
    }

    var windowModels: WindowModels {
        WindowModels(library: library, pairing: pairing, presence: presence, sending: sending, clip: clip, jobs: jobs)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let file = UserDefaults.standard.string(forKey: "checkDesk") {
            Task {
                await macDesk.check(writingTo: URL(filePath: file))
                exit(0)
            }
            return
        }
        if let folder = UserDefaults.standard.string(forKey: "checkLock") {
            Task {
                await LockCheck(folder: URL(filePath: folder)).run(lock: RealMacControls().lock)
                exit(0)
            }
            return
        }
        #endif
        putMacSoundBack()
        let models = NotchModels(
            pairing: pairing, sending: sending, receiving: receiving, network: network, jobs: jobs, clip: clip,
            remote: remote, control: control.remote, voice: voice
        )
        let slide = SlideWindow(presence: presence)
        self.slide = slide
        notch = NotchController(models: models, share: share) { await slide.swallow($0, on: $1) }
        shortcut = SendShortcut { [clip] in Task { await clip.send() } }
        lockWatch = LockWatch { [voice, curtain, control] isLocked in
            voice.lockChanged(isLocked: isLocked)
            if !isLocked { curtain.macUnlocked() }
            control.lockChanged(isLocked: isLocked, isCovered: curtain.isDrawn)
        }
        receiving.sound = sound
        sound.onMicrophone = { [voice] in voice.microphoneChanged() }
        followPhone()
        followDisks()
        // The notch must know at once whether a phone is paired, before the panel is ever opened.
        NSApp.servicesProvider = finderService
        Task {
            await pairing.load()
            finderService.delivery.pairingLoaded()
        }
    }

    /// Unlocked from the phone, with nobody here. Without this app, nothing would lock it again.
    func applicationWillTerminate(_ notification: Notification) {
        unlocking.phoneLeft()
        curtain.phoneLeft()
    }

    /// The folder for received files may be on a disk that comes and goes.
    private func followDisks() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [receiving] _ in
                MainActor.assumeIsolated { receiving.disksChanged() }
            }
        }
    }

    /// Tells everyone whenever a phone was paired or removed, or when another one is in use.
    private func followPhone() {
        withObservationTracking {
            _ = pairing.saved
        } onChange: {
            // This runs just before the change, so look again right after it.
            Task { @MainActor [self] in
                let saved = Set(pairing.saved.map(\.fingerprint))
                presence.phoneChanged(saved: saved)
                sending.phoneChanged()
                remote.phoneChanged(saved: saved)
                control.remote.phoneChanged(saved: saved)
                guarding.phoneChanged(isPaired: !pairing.saved.isEmpty)
                anywhere.phonesChanged()
                // Before everyone is cut off, so that the next one knows why and comes right back.
                turns.changed()
                receiving.phoneChanged(pairing.pair, trust: pairing.trust)
                followPhone()
            }
        }
    }
}

extension AppDelegate {
    /// A link from the phone opens only after a yes at the Mac. Everything else goes to the clipboard.
    private static func take(_ sent: SentText, _ clip: ClipModel) {
        guard sent.opens, let link = sent.link, !sent.isNearby else {
            clip.take(sent)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Open the link from your phone?"
        alert.informativeText = link.absoluteString
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Open")
        if alert.runModal() == .alertSecondButtonReturn { clip.take(sent) }
    }

    private static func makeDisplay(live: LivePhone, pairing: PairingModel) -> DisplayModel {
        DisplayModel(live: live, hooks: DisplayModel.Hooks(
            mayRecord: { CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() },
            make: { try await PhoneScreen.open($0, name: pairing.phone?.name ?? "Phone") }
        ))
    }

    /// The phone hears about the agent's job each time it connects.
    private static func tell(_ desk: JobDesk, about live: LivePhone) {
        let events = live.events()
        Task { for await event in events { if case .here = event { await desk.phoneIsHere() } } }
    }
}
