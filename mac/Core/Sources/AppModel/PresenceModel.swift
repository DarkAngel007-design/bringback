import Core
import Foundation
import Observation

/// Whether the paired phone is there right now, and what the person is sliding over from it.
@MainActor @Observable
public final class PresenceModel {
    /// Something on its way out of the phone, under the person's finger.
    public struct Slide: Equatable, Sendable {
        public let drag: Drag
        /// From the left edge of the phone (0) to the right (1).
        public fileprivate(set) var across = 0.5
        /// From the phone (0) to far enough to drop (1).
        public fileprivate(set) var out = 0.0
        public fileprivate(set) var isDropped = false
    }

    public private(set) var isHere = false
    public private(set) var slide: Slide?

    private let live: LivePhone
    private let pair: @MainActor () -> (mac: DeviceIdentity, phone: PairedPhone)?
    private let pauses: [Duration]
    private let linger: Duration
    private var following: Task<Void, Never>?
    private var calling: Task<Void, Never>?
    private var ending: Task<Void, Never>?

    /// `pauses` are the waits before each call to a phone that is gone. The last one repeats.
    /// `linger` is how long a dropped thing stays, until the file itself shows up.
    public init(
        live: LivePhone,
        pair: @escaping @MainActor () -> (mac: DeviceIdentity, phone: PairedPhone)?,
        pauses: [Duration] = [.seconds(5), .seconds(15), .seconds(30), .seconds(60)],
        linger: Duration = .seconds(4)
    ) {
        self.live = live
        self.pair = pair
        self.pauses = pauses
        self.linger = linger
        // Listens from now on, and not only once the task gets its turn.
        let events = live.events()
        following = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.take(event)
            }
        }
    }

    /// Call when a phone was paired, replaced or removed.
    public func phoneChanged() {
        calling?.cancel()
        live.forget()
    }

    private func take(_ event: LivePhone.Event) {
        switch event {
        case .here:
            isHere = true
            calling?.cancel()
        case .gone:
            isHere = false
            slide = nil
            call()
        case .drag(let message):
            follow(message)
        }
    }

    private func follow(_ message: LiveMessage) {
        switch message {
        case .ready: break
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

    /// The file itself has arrived, so its picture is not needed any more.
    public func fileArrived() {
        guard slide?.isDropped == true else { return }
        ending?.cancel()
        slide = nil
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
