import Core
import Foundation
import Observation
import os

/// The few things on this Mac that the phone can control. A test can stand in for it.
@MainActor
public protocol MacControls {
    /// From 0 to 100, or nil if the speakers have none to set.
    var volume: Int? { get set }
    var isKeptAwake: Bool { get set }
    /// Whether the lock screen is there.
    var isLocked: Bool { get }
    func lock()
    /// Nil if the speakers cannot be muted.
    var isMuted: Bool? { get set }
    /// Nil for a Mac without one.
    var battery: RemoteStatus.Battery? { get }
    /// Whether macOS lets us press keys.
    var mayPress: Bool { get }
    func press(_ key: MediaKey)
    func turnDisplayOff()
}

/// The phone as a remote for this Mac: asks the person here first, and shows when it is in use.
@MainActor @Observable
public final class RemoteModel {
    /// The name of a phone that wants to become the remote. It waits for an answer.
    public private(set) var asking: String?
    /// Whether the paired phone may open the remote.
    public private(set) var isAllowed = false
    /// Whether the remote is open right now.
    public private(set) var isOpen = false
    public private(set) var isKeptAwake = false

    /// Called when the person here has allowed a phone, before the phone hears of it.
    @ObservationIgnored public var onAllowed: (() -> Void)?

    /// Called when it was open and is not any more, whoever closed it.
    @ObservationIgnored public var onClosed: (() -> Void)?

    /// Called when the person on the phone wants this Mac to stay unlocked after they leave.
    @ObservationIgnored public var onKeepUnlocked: (() -> Void)?

    /// Makes the displays black or not, or with nil only says how it is. For control only.
    @ObservationIgnored public var curtain: ((Bool?) async -> Bool)?

    /// Turns the watch of this Mac on or off, or with nil only says how it is.
    @ObservationIgnored public var watch: ((Bool?) -> RemoteStatus.Watch)?

    /// Put into the server, which asks it about every message.
    @ObservationIgnored public private(set) lazy var gate = makeGate()

    public let purpose: RemotePurpose
    private let store: any SecretStore
    private var controls: any MacControls
    private let phone: @MainActor () -> PairedPhone?
    private let waits: Duration
    private let logger = Logger(subsystem: AppInfo.name, category: "remote")
    private var answer: CheckedContinuation<Bool, Never>?
    private var givingUp: Task<Void, Never>?
    private var closing: Task<Void, Never>?

    /// `waits` is how long the question stays without an answer.
    public init(
        store: any SecretStore, purpose: RemotePurpose = .remote, controls: any MacControls,
        phone: @escaping @MainActor () -> PairedPhone?, waits: Duration = .seconds(60)
    ) {
        self.store = store
        self.purpose = purpose
        self.controls = controls
        self.phone = phone
        self.waits = waits
    }

    private func makeGate() -> RemoteGate {
        let hooks = RemoteGate.Hooks(
            ask: { [weak self] in await self?.ask() ?? false },
            act: { [weak self] in await self?.act($0) ?? RemoteStatus(volume: nil, isAwake: false) },
            openUntil: { [weak self] in await self?.show(openUntil: $0) }
        )
        return RemoteGate(store: store, purpose: purpose, hooks: hooks, log: { [logger] in logger.info("\($0)") })
    }

    /// The person has decided about the phone that is asking.
    public func answer(_ isWelcome: Bool) {
        givingUp?.cancel()
        asking = nil
        if isWelcome {
            isAllowed = true
            onAllowed?()
        }
        answer?.resume(returning: isWelcome)
        answer = nil
    }

    /// The person does not want the phone to control this Mac any more.
    public func turnOff() {
        isAllowed = false
        stayAwake(false)
        guard let phone = phone()?.fingerprint else { return }
        Task {
            do {
                try await gate.turnOff(phone)
            } catch {
                logger.error("Could not forget the key of the remote: \(error)")
            }
        }
    }

    /// Call when a phone was paired or removed, or when another one is in use. A key goes with its phone.
    public func phoneChanged(saved: Set<Fingerprint>) {
        answer(false)
        let now = phone()?.fingerprint
        if now == nil { stayAwake(false) }
        Task {
            do {
                try await gate.keepOnly(saved, inUse: now)
            } catch {
                logger.error("Could not forget the key of the remote: \(error)")
            }
            isAllowed = if let now { await gate.allows(now) } else { false }
        }
    }

    public func stayAwake(_ isKept: Bool) {
        controls.isKeptAwake = isKept
        isKeptAwake = controls.isKeptAwake
    }

    private func ask() async -> Bool {
        guard answer == nil, let phone = phone() else { return false }
        return await withCheckedContinuation { waiting in
            answer = waiting
            asking = phone.name
            givingUp = Task {
                try? await Task.sleep(for: waits)
                if !Task.isCancelled { answer(false) }
            }
        }
    }

    private func act(_ action: RemoteAction) async -> RemoteStatus {
        var isCovered = false
        if purpose == .control {
            if action == .keepUnlocked { onKeepUnlocked?() }
            let wanted: Bool? = if case .curtain(let isOn) = action { isOn } else { nil }
            isCovered = await curtain?(wanted) ?? false
        }
        // Its key says nothing about these. They have a lock of their own.
        switch purpose == .remote ? action : .status {
        case .status, .keepUnlocked, .curtain: break
        case .lock: controls.lock()
        case .awake(let isKept): stayAwake(isKept)
        case .volume(let volume): controls.volume = volume
        case .watch(let isOn): _ = watch?(isOn)
        case .mute(let isMuted): controls.isMuted = isMuted
        case .press(let key): if controls.mayPress { controls.press(key) }
        case .displayOff: controls.turnDisplayOff()
        }
        let quick = purpose == .remote ? RemoteStatus.Quick(
            mayPress: controls.mayPress, isMuted: controls.isMuted, battery: controls.battery
        ) : nil
        return RemoteStatus(
            volume: controls.volume, isAwake: controls.isKeptAwake, isLocked: controls.isLocked,
            watch: watch?(nil) ?? .notAllowed, isCovered: isCovered, quick: quick
        )
    }

    private func show(openUntil end: Date?) {
        closing?.cancel()
        guard let end else { return closed() }
        isOpen = true
        closing = Task {
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow))
            if !Task.isCancelled { closed() }
        }
    }

    private func closed() {
        guard isOpen else { return }
        isOpen = false
        onClosed?()
    }
}
