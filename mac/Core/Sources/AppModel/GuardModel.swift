import Core
import Foundation
import Observation
import os

/// What the watch needs from this Mac. A test can stand in for it.
@MainActor
public protocol MacSenses {
    func sample() -> GuardSample
    /// Whether macOS lets us use the camera, without asking.
    var mayPhotograph: Bool { get }
    /// Asks the person at this Mac, if macOS has not done so yet.
    func askForCamera() async -> Bool
    func photo() async throws -> Data
    /// A sleeping Mac notices nothing.
    func stayAwake(_ isKept: Bool)
}

/// Watches this Mac while it is locked, and tells the phone who was there. See decision 061.
@MainActor @Observable
public final class GuardModel {
    public private(set) var isOn = false
    public private(set) var problem: Notice?
    /// Alerts that have not reached the phone yet.
    public private(set) var waiting = 0

    private static let key = "watchesWhileLocked"
    private let senses: any MacSenses
    private let post: AlertPost
    private let defaults: UserDefaults
    private let pause: Duration
    private let ownerNeeds: Duration
    private let logger = Logger(subsystem: AppInfo.name, category: "guard")
    private var watching: Task<Void, Never>?
    private var following: Task<Void, Never>?

    public static var folder: URL { URL.applicationSupportDirectory.appending(path: "\(AppInfo.name)/alerts") }

    /// `pause` is the time between two looks, and `ownerNeeds` the time from a touch to the finger on the sensor.
    public init(
        senses: any MacSenses, live: LivePhone, folder: URL = GuardModel.folder, defaults: UserDefaults = .standard,
        pause: Duration = .seconds(1), ownerNeeds: Duration = .seconds(20),
        pair: @escaping @MainActor () -> (mac: DeviceIdentity, phone: PairedPhone)?
    ) {
        self.senses = senses
        self.defaults = defaults
        self.pause = pause
        self.ownerNeeds = ownerNeeds
        post = AlertPost(folder: folder) { message in
            guard let pair = await pair(), let place = live.address else { throw LinkError.closedEarly }
            try await LinkClient(identity: pair.mac).send(alert: message, to: place, expecting: pair.phone.fingerprint)
        }
        let events = live.events()
        following = Task { [weak self] in
            for await event in events { if case .here = event { await self?.deliver() } }
        }
        if defaults.bool(forKey: Self.key) { start() }
    }

    /// The person at this Mac has turned the switch. macOS may ask about the camera now.
    public func turn(on isWanted: Bool) async {
        guard isWanted else { return stop() }
        guard await senses.askForCamera() else {
            problem = .mayNotPhotograph
            return
        }
        start()
    }

    /// From the phone. Nobody may be here to answer macOS, so it works only once the camera was allowed.
    public func fromPhone(_ isOn: Bool?) -> RemoteStatus.Watch {
        switch isOn {
        case true where senses.mayPhotograph: start()
        case false: stop()
        default: break
        }
        return self.isOn ? .active : senses.mayPhotograph ? .off : .notAllowed
    }

    /// Call when a phone was paired or removed.
    public func phoneChanged(isPaired: Bool) {
        guard !isPaired else { return }
        stop()
        Task {
            await post.forget()
            waiting = 0
        }
    }

    private func start() {
        problem = nil
        guard !isOn else { return }
        isOn = true
        defaults.set(true, forKey: Self.key)
        senses.stayAwake(true)
        watching = Task { [weak self, pause] in
            var watchman = Watchman()
            while !Task.isCancelled {
                guard let self else { return }
                switch watchman.look(at: self.senses.sample(), date: .now) {
                case .alert(let what): await self.report(what)
                case .owner: await self.ownerIsHere()
                case nil: break
                }
                try? await Task.sleep(for: pause)
            }
        }
    }

    private func stop() {
        problem = nil
        guard isOn else { return }
        isOn = false
        defaults.set(false, forKey: Self.key)
        watching?.cancel()
        senses.stayAwake(false)
    }

    /// Unlocked with a finger. Whoever touched the Mac a moment ago was the same person.
    private func ownerIsHere() async {
        logger.info("Unlocked by its owner")
        await post.dropHeld()
        waiting = await post.flush()
    }

    private func report(_ what: GuardAlert.What) async {
        let date = Date.now
        logger.info("Noticed \(what.rawValue, privacy: .public)")
        var photo: Data?
        // A closed lid shows nothing but the keyboard.
        if what != .lidClosed {
            do { photo = try await senses.photo() } catch {
                logger.error("No photo: \(type(of: error))")
                if !senses.mayPhotograph { problem = .mayNotPhotograph }
            }
        }
        let alert = GuardAlert(what, at: date, photo: photo)
        // The owner also touches the Mac before unlocking it. Everything else is told at once.
        let isHeld = what == .touched || what == .lidOpened
        do { try await post.add(alert, isHeld: isHeld) } catch {
            logger.error("Could not save an alert: \(error)")
        }
        // Watching goes on in the meantime.
        Task { [ownerNeeds] in
            if isHeld {
                try? await Task.sleep(for: ownerNeeds)
                await post.release(alert.id)
            }
            await deliver()
        }
    }

    private func deliver() async {
        waiting = await post.flush()
        guard waiting > 0 else { return }
        logger.info("\(self.waiting) alerts wait for the phone")
    }
}

extension Notice {
    public static let mayNotPhotograph = Notice(
        title: "\(AppInfo.name) can't use the camera",
        nextStep: "Allow \(AppInfo.name) under Camera in System Settings, then turn on Watch This Mac again."
    )
}
