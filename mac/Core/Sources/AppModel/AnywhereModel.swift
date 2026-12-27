import Core
import Foundation
import Observation
import os

/// A way to the phone from outside of the Wi-Fi. A test can stand in for it.
public protocol Tunnel: Sendable {
    /// This Mac's public key, for the phone to find it. `secret` has 32 random bytes.
    func id(secret: Data) throws -> String
    /// Lets this phone, and no other, through to `server`, a port on this Mac.
    func open(secret: Data, phone: String, server: Int) async throws
    func close() async
    /// The way back to the phone, if something that comes from this port on this Mac came through here.
    func back(from source: Int) -> PhoneAddress?
}

/// Lets the paired phone reach this Mac from anywhere, if the person at the Mac allows it. Pairing asks for that.
///
/// The tunnel only carries what the two say to each other anyway. That stays encrypted with the keys
/// from pairing, and the server still refuses everyone else.
@MainActor @Observable
public final class AnywhereModel {
    public enum State: Equatable, Sendable {
        case off
        /// On, but the two have not told each other how to find them. They do so at home.
        case waitingForPhone
        case ready
        case failed
    }

    public private(set) var state = State.off
    public private(set) var isOn: Bool

    /// Never shown to anyone. Both keys only help to find each other.
    private struct Keys: Codable {
        var secret: Data
        var phone: String?
        var paired: Fingerprint?
        /// Whether the phone has heard the way to this Mac. If not, it cannot come from outside.
        var isToldToPhone: Bool?
    }

    private static let item = "anywhere"
    private static let key = "isReachableFromAnywhere"
    private let tunnel: any Tunnel
    private let live: LivePhone
    private let store: any SecretStore
    private let defaults: UserDefaults
    private let phone: @MainActor () -> PairedPhone?
    private let logger = Logger(subsystem: AppInfo.name, category: "anywhere")
    private var server: Int?
    private var following: Task<Void, Never>?
    private var change: Task<Void, Never>?

    public init(
        tunnel: any Tunnel, live: LivePhone, store: any SecretStore, defaults: UserDefaults = .standard,
        phone: @escaping @MainActor () -> PairedPhone?
    ) {
        self.tunnel = tunnel
        self.live = live
        self.store = store
        self.defaults = defaults
        self.phone = phone
        isOn = defaults.bool(forKey: Self.key)
        live.throughTunnel { tunnel.back(from: $0) }
        let events = live.events()
        following = Task { [weak self] in
            for await event in events {
                if case .anywhere(let id) = event { self?.heard(id) }
            }
        }
    }

    public func turn(on isOn: Bool) {
        self.isOn = isOn
        defaults.set(isOn, forKey: Self.key)
        tellPhone()
        update()
    }

    /// Call when a phone was paired just now, with what the person at the Mac has answered.
    public func paired(isAllowed: Bool) {
        guard isAllowed, let now = phone(), var keys = load() ?? fresh() else { return turn(on: false) }
        // The same phone may still be on the line. Another one hears of it when it says hello.
        if keys.paired == now.fingerprint { return turn(on: true) }
        keys.phone = nil
        keys.paired = now.fingerprint
        keys.isToldToPhone = nil
        guard save(keys) else { return turn(on: false) }
        isOn = true
        defaults.set(true, forKey: Self.key)
        update()
    }

    /// Call whenever the server listens at another port, or not at all.
    public func serverChanged(to port: Int?) {
        server = port
        update()
    }

    /// Call when a phone was paired, replaced or removed. The next one has to be allowed again.
    public func phoneChanged() {
        guard let now = phone() else { return turn(on: false) }
        if let paired = load()?.paired, paired != now.fingerprint { turn(on: false) }
        update()
    }

    private func heard(_ id: String) {
        guard let now = phone(), var keys = load() ?? fresh() else { return }
        if keys.phone != id || keys.paired != now.fingerprint {
            keys.phone = id
            keys.paired = now.fingerprint
            keys.isToldToPhone = nil
            save(keys)
            update()
        }
        tellPhone()
    }

    private func tellPhone() {
        guard var keys = load() ?? fresh() else { return }
        let id = isOn ? try? tunnel.id(secret: keys.secret) : nil
        // Away from home, the phone keeps what it heard last.
        guard live.sayAnywhere(id: id), keys.isToldToPhone != (id != nil) else { return }
        keys.isToldToPhone = id != nil
        save(keys)
        if state == .waitingForPhone, id != nil, keys.phone != nil { update() }
    }

    private func update() {
        let earlier = change
        change = Task {
            // One change at a time, so that two tunnels are never open at once.
            await earlier?.value
            await tunnel.close()
            guard isOn, let server else { return state = .off }
            guard let keys = load(), let id = keys.phone, keys.paired == phone()?.fingerprint else {
                return state = .waitingForPhone
            }
            do {
                try await tunnel.open(secret: keys.secret, phone: id, server: server)
                state = load()?.isToldToPhone == true ? .ready : .waitingForPhone
            } catch {
                logger.error("Could not open the way from anywhere: \(error)")
                state = .failed
            }
        }
    }

    private func load() -> Keys? {
        do {
            return try store.read(Self.item).map { try JSONDecoder().decode(Keys.self, from: $0) }
        } catch {
            logger.error("Could not read the keys for anywhere: \(error)")
            return nil
        }
    }

    private func fresh() -> Keys? {
        var generator = SystemRandomNumberGenerator()
        let keys = Keys(secret: Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
        return save(keys) ? keys : nil
    }

    @discardableResult
    private func save(_ keys: Keys) -> Bool {
        do {
            try store.write(Self.item, JSONEncoder().encode(keys))
            return true
        } catch {
            logger.error("Could not save the keys for anywhere: \(error)")
            return false
        }
    }
}
