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
        /// Pairing again would replace this phone, so ask first.
        case confirmReplace(PairedPhone)
        case confirmUnpair(PairedPhone)
        case scan(qrContent: Data, until: Date)
        case compare(name: String, code: String, until: Date)
        case notice(Notice)
    }

    public private(set) var screen = Screen.loading
    /// The paired phone. Kept here as well as in `phones`, because the app watches it for changes.
    public private(set) var phone: PairedPhone?

    /// The person's answer while pairing: may the new phone also come from outside of the Wi-Fi?
    public var isAllowedFromAnywhere = true
    /// Called with that answer once a phone is paired, and not if pairing ends in any other way.
    @ObservationIgnored public var onPaired: ((_ isAllowedFromAnywhere: Bool) -> Void)?

    /// The name of a phone that has just unpaired by itself, for a short message.
    public var lastLeft: String?

    private let store: any SecretStore
    private let hosts: [String]?
    private let bindTo: String
    private let lifetime: TimeInterval
    private let logger = Logger(subsystem: AppInfo.name, category: "pairing")
    private var identity: DeviceIdentity?
    private var phones: PairedPhones?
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
            self.phones = phones
            goHome()
        } catch {
            logger.error("Could not load the saved key: \(error)")
            screen = .notice(.keychainUnreadable)
        }
    }

    /// The person wants to pair. Warns first if that would replace a phone.
    public func startPairing() async {
        if let phone = phones?.current {
            screen = .confirmReplace(phone)
        } else {
            await showCode()
        }
    }

    /// Opens pairing and shows the QR code.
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

    public func askToUnpair() {
        if let phone = phones?.current { screen = .confirmUnpair(phone) }
    }

    public func unpair() {
        do {
            try phones?.removeAll()
            goHome()
        } catch {
            logger.error("Could not unpair: \(error)")
            screen = .notice(.couldNotUnpair)
        }
    }

    /// The person has unpaired on the phone. A new pairing that is under way goes on.
    public func phoneLeft() {
        guard let phone else { return }
        do {
            try phones?.removeAll()
        } catch {
            logger.error("Could not unpair after the phone did: \(error)")
            screen = .notice(.couldNotUnpair)
            return
        }
        switch screen {
        case .scan, .compare: self.phone = nil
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
        let current = phones?.current
        if phone != current { phone = current }
        screen = current.map(Screen.paired) ?? .notPaired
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
    static let couldNotUnpair = Notice(
        title: "The phone couldn't be removed",
        nextStep: "It is still paired. Allow access to the Keychain when macOS asks, then try again."
    )
}
