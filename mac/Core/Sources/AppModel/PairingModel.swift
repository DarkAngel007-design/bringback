import Core
import Foundation
import Observation
import os

/// Something to tell the person: what happened, and what they can do next.
public struct Notice: Equatable, Sendable {
    public let title: String
    public let nextStep: String
}

/// Decides what the menu bar panel shows while pairing. It holds no drawing code.
@MainActor @Observable
public final class PairingModel {
    public enum Screen: Equatable, Sendable {
        case loading
        case notPaired
        case paired(PairedPhone)
        case confirmUnpair(PairedPhone)
        case scan(qrContent: Data, until: Date)
        case compare(name: String, code: String, until: Date)
        case notice(Notice)
    }

    public private(set) var screen = Screen.loading
    /// The phone in use. Kept here as well as in `phones`, because the app watches it for changes.
    public private(set) var phone: PairedPhone?
    /// All saved phones, with the one in use first.
    public private(set) var saved: [PairedPhone] = []

    /// The person's answer while pairing: may the new phone also come from outside of the Wi-Fi?
    public var isAllowedFromAnywhere = true
    /// Called with that answer once a phone is paired, and not if pairing ends in any other way.
    @ObservationIgnored public var onPaired: ((_ isAllowedFromAnywhere: Bool) -> Void)?

    /// Called when the person has unpaired a phone here.
    @ObservationIgnored public var onUnpaired: ((Fingerprint) -> Void)?

    /// The name of a phone that has just unpaired by itself, for a short message.
    public var lastLeft: String?

    private let store: any SecretStore
    private let hosts: [String]?
    private let bindTo: String
    private let lifetime: TimeInterval
    private let logger = Logger(subsystem: AppInfo.name, category: "pairing")
    private var identity: DeviceIdentity?
    private var phones: PairedPhones? { shared.with { $0 } }
    /// Also asked from outside of the interface, for each connection.
    private nonisolated let shared = Locked<PairedPhones?>(nil)
    private var session: PairingSession?
    private var watching: Task<Void, Never>?

    /// This Mac's key and the phone it is paired with, or nil if either is missing.
    public var pair: (mac: DeviceIdentity, phone: PairedPhone)? {
        guard let identity, let phone else { return nil }
        return (identity, phone)
    }

    /// Which phones may connect right now. Nobody, until the saved phone has been read.
    public var trust: TrustCheck {
        guard let phones else { return { _ in false } }
        return { phones.contains($0) }
    }

    /// The key of the phone in use, for the server.
    public nonisolated var inUse: @Sendable () -> Fingerprint? {
        { [shared] in shared.with { $0 }?.current?.fingerprint }
    }

    /// `hosts`, `bindTo` and `lifetime` are there for tests. The app uses the defaults.
    public init(
        store: any SecretStore,
        hosts: [String]? = nil,
        bindTo: String = "0.0.0.0",
        lifetime: TimeInterval = 120
    ) {
        self.store = store
        self.hosts = hosts
        self.bindTo = bindTo
        self.lifetime = lifetime
    }

    /// Reads the saved key and phone. Safe to call again after a problem.
    public func load() async {
        guard phones == nil else { return }
        screen = .loading
        do {
            // The Keychain may stop to ask the person, so this must not block the interface.
            let (identity, phones) = try await Task.detached { [store] in
                (try DeviceIdentity.loadOrCreate(in: store), try PairedPhones(store: store))
            }.value
            self.identity = identity
            shared.with { $0 = phones }
            goHome()
        } catch {
            logger.error("Could not load the saved key: \(error)")
            screen = .notice(.keychainUnreadable)
        }
    }

    /// The person has chosen this phone, here or on the phone itself. The others wait.
    public func use(_ phone: Fingerprint) {
        do {
            if try phones?.use(phone) == true { refresh() }
        } catch {
            logger.error("Could not use another phone: \(error)")
            screen = .notice(.couldNotSwitch)
        }
    }

    /// Opens pairing and shows the QR code. Phones that are saved already stay saved.
    public func showCode() async {
        await stopPairing()
        guard let identity, let phones else { return await load() }
        isAllowedFromAnywhere = true
        let session = PairingSession(
            identity: identity,
            phones: phones,
            lifetime: .seconds(lifetime),
            log: { [logger] in logger.info("\($0)") }
        )
        self.session = session
        do {
            let offer = try await session.open(hosts: hosts, bindTo: bindTo)
            screen = .scan(qrContent: try offer.qrContent(), until: deadline)
            watching = Task { [weak self] in
                for await event in session.events {
                    guard !Task.isCancelled else { return }
                    self?.show(event)
                }
            }
        } catch PairingError.noNetwork {
            screen = .notice(.noNetwork)
        } catch {
            logger.error("Could not start pairing: \(error)")
            screen = .notice(.couldNotStart)
        }
    }

    /// The person says the digits match.
    public func confirm() async {
        do {
            try await session?.confirm()
        } catch {
            // The session reports the outcome as an event too, and that is what changes the screen.
            logger.error("Could not finish pairing: \(error)")
        }
    }

    /// Leaves pairing, or a question, without changing anything.
    public func cancel() async {
        await stopPairing()
        goHome()
    }

    public func askToUnpair(_ phone: PairedPhone) { screen = .confirmUnpair(phone) }

    public func unpair(_ phone: PairedPhone) {
        do {
            try phones?.remove(phone.fingerprint)
            onUnpaired?(phone.fingerprint)
            goHome()
        } catch {
            logger.error("Could not unpair: \(error)")
            screen = .notice(.couldNotUnpair)
        }
    }

    /// As `phoneLeft`, for whichever phone is in use.
    public func phoneInUseLeft() {
        if let phone { phoneLeft(phone.fingerprint) }
    }

    /// The person has unpaired on the phone. A new pairing that is under way goes on.
    public func phoneLeft(_ fingerprint: Fingerprint) {
        guard let phone = saved.first(where: { $0.fingerprint == fingerprint }) else { return }
        do {
            try phones?.remove(fingerprint)
        } catch {
            logger.error("Could not unpair after the phone did: \(error)")
            screen = .notice(.couldNotUnpair)
            return
        }
        switch screen {
        case .scan, .compare: refresh()
        default: goHome()
        }
        lastLeft = phone.name
    }

    /// The person has read a notice.
    public func dismiss() async {
        if phones == nil { await load() } else { goHome() }
    }

    private var deadline: Date { Date().addingTimeInterval(lifetime) }

    private func goHome() {
        refresh()
        screen = phone.map(Screen.paired) ?? .notPaired
    }

    private func refresh() {
        let now = phones?.all ?? []
        if saved != now { saved = now }
        if phone != now.first { phone = now.first }
        if case .paired = screen, let phone { screen = .paired(phone) }
    }

    private func stopPairing() async {
        watching?.cancel()
        watching = nil
        await session?.decline()
        session = nil
    }

    private func show(_ event: PairingSession.Event) {
        switch event {
        case .compare(let name, let code): screen = .compare(name: name, code: code, until: deadline)
        case .ended(.paired):
            goHome()
            onPaired?(isAllowedFromAnywhere)
        case .ended(.declined): goHome()
        case .ended(.expired): screen = .notice(.expired)
        case .ended(.notSaved): screen = .notice(.phoneNotSaved)
        }
    }
}

extension Notice {
    static let keychainUnreadable = Notice(
        title: "Can't read the Keychain",
        nextStep: "It holds the key that \(AppInfo.name) uses. Allow access when macOS asks, then try again."
    )
    static let noNetwork = Notice(
        title: "Your Mac isn't on a network",
        nextStep: "Join the same Wi-Fi as your phone, or your phone's hotspot. Then try again."
    )
    static let couldNotStart = Notice(
        title: "Pairing couldn't start",
        nextStep: "Try again. If it keeps happening, quit \(AppInfo.name) and open it again."
    )
    static let expired = Notice(
        title: "The code ran out of time",
        nextStep: "Codes last two minutes. Pair again to get a new one."
    )
    static let phoneNotSaved = Notice(
        title: "The phone couldn't be saved",
        nextStep: "Allow access to the Keychain when macOS asks, then pair again."
    )
    static let couldNotSwitch = Notice(
        title: "Couldn't switch to that phone",
        nextStep: "Allow access to the Keychain when macOS asks, then try again."
    )
    static let couldNotUnpair = Notice(
        title: "The phone couldn't be removed",
        nextStep: "It is still paired. Allow access to the Keychain when macOS asks, then try again."
    )
}
