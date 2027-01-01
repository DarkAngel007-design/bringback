import Core
import Foundation
import Observation

/// Whether the paired phone is there right now, and what the person is sliding over from it.
@MainActor @Observable
public final class PresenceModel {
    /// Something on its way out of the phone, under the person's finger.
    public struct Slide: Equatable, Sendable {
        public let drag: Drag

        /// Also for what goes the other way, from this Mac into the notch.
        public init(drag: Drag, across: Double = 0.5, out: Double = 0, isDropped: Bool = false) {
            self.drag = drag
            self.across = across
            self.out = out
            self.isDropped = isDropped
        }

        /// From the left edge of the phone (0) to the right (1).
        public fileprivate(set) var across: Double
        /// From the phone (0) to far enough to drop (1).
        public fileprivate(set) var out: Double
        public fileprivate(set) var isDropped: Bool
    }

    /// What the phone said last about its battery.
    public struct Battery: Equatable, Sendable {
        public let now: PhoneBattery
        public let date: Date
    }

    public private(set) var isHere = false
    /// Stays when the phone leaves, so that the person still sees how full it was.
    /// Nil if the phone never said so, as with an earlier version of its app.
    public private(set) var battery: Battery?
    public private(set) var slide: Slide?

    private let live: LivePhone
    private let pair: @MainActor () -> (mac: DeviceIdentity, phone: PairedPhone)?
    private let pauses: [Duration]
    private let linger: Duration
    private let goodbyePauses: [Duration]
    /// Called when the person has unpaired on the phone.
    private let phoneLeft: @MainActor () -> Void
    private var known: (mac: DeviceIdentity, phone: PairedPhone)?
    private var leftByItself = false
    private var following: Task<Void, Never>?
    private var calling: Task<Void, Never>?
    private var ending: Task<Void, Never>?

    /// `pauses` are the waits before each call to a phone that is gone. The last one repeats.
    /// `linger` is how long a dropped thing stays, so it can be seen going into the notch.
    /// `goodbyePauses` are the waits before each try to tell a phone that it was unpaired here.
    public init(
        live: LivePhone,
        pair: @escaping @MainActor () -> (mac: DeviceIdentity, phone: PairedPhone)?,
        pauses: [Duration] = [.seconds(5), .seconds(15), .seconds(30), .seconds(60)],
        linger: Duration = .seconds(1),
        goodbyePauses: [Duration] = [.zero, .seconds(3), .seconds(10)] + Array(repeating: .seconds(30), count: 40),
        phoneLeft: @escaping @MainActor () -> Void = {}
    ) {
        self.live = live
        self.pair = pair
        self.pauses = pauses
        self.linger = linger
        self.goodbyePauses = goodbyePauses
        self.phoneLeft = phoneLeft
        // Listens from now on, and not only once the task gets its turn.
        let events = live.events()
        following = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.take(event)
            }
        }
    }

    /// Call when a phone was paired or removed, or when another one is in use. `saved` are all that are trusted.
    public func phoneChanged(saved: Set<Fingerprint> = []) {
        let now = pair()
        if known?.phone.fingerprint != now?.phone.fingerprint { battery = nil }
        // Whoever was paired until now should know at once, and not find out by failing.
        if let old = known, old.phone.fingerprint != now?.phone.fingerprint, !saved.contains(old.phone.fingerprint),
           !leftByItself,
           let place = live.address ?? live.lastAddress {
            // The open line is quickest. The request makes sure of it, also if the line was broken.
            live.sayUnpaired()
            sayGoodbye(to: old.phone.fingerprint, at: place, as: old.mac)
        }
        known = now
        leftByItself = false
        calling?.cancel()
        live.forget()
    }

    /// Keeps trying for a while, because the phone may be away just now.
    private func sayGoodbye(to phone: Fingerprint, at place: PhoneAddress, as mac: DeviceIdentity) {
        Task { [weak self, goodbyePauses] in
            for pause in goodbyePauses {
                try? await Task.sleep(for: pause)
                // Paired again meanwhile.
                guard let self, self.known?.phone.fingerprint != phone else { return }
                if (try? await LinkClient(identity: mac).unpair(at: place, expecting: phone)) != nil { return }
            }
        }
    }

    private func take(_ event: LivePhone.Event) {
        switch event {
        case .here:
            isHere = true
            calling?.cancel()
            live.askForBattery()
        case .gone:
            isHere = false
            slide = nil
            call()
        case .drag(let message):
            follow(message)
        case .unpaired:
            leftByItself = true
            phoneLeft()
        case .battery(let now): battery = Battery(now: now, date: .now)
        case .anywhere, .input: break
        }
    }

    private func follow(_ message: LiveMessage) {
        switch message {
        case .ready, .unpaired, .take, .anywhere, .battery, .input: break
        case .dragStarted(let drag):
            ending?.cancel()
            slide = Slide(drag: drag)
        case .dragMoved(let id, let across, let out):
            guard slide?.drag.id == id, slide?.isDropped == false else { return }
            slide?.across = across
            slide?.out = out
        case .dragEnded(let id, let dropped):
            guard slide?.drag.id == id else { return }
            guard dropped else {
                slide = nil
                return
            }
            slide?.out = 1
            slide?.isDropped = true
            ending = Task {
                try? await Task.sleep(for: linger)
                if !Task.isCancelled { slide = nil }
            }
        }
    }

    /// Calls the phone where it was last. If this Mac has a new address, the phone does not know
    /// it, but sees from this call where we are now, and connects again.
    private func call() {
        calling?.cancel()
        calling = Task {
            var round = 0
            while !Task.isCancelled, !isHere {
                try? await Task.sleep(for: pauses[min(round, pauses.count - 1)])
                round += 1
                guard !Task.isCancelled, let (mac, phone) = pair(), let place = live.lastAddress else { return }
                // No answer is no problem. Usually the phone has just left the Wi-Fi.
                _ = try? await LinkClient(identity: mac)
                    .get("/v1/hello", host: place.host, port: place.port, expecting: phone.fingerprint)
            }
        }
    }
}
