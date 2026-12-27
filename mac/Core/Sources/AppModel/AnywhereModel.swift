import Core
import Foundation
import Observation
import os

/// A way to the phone from outside of the Wi-Fi. A test can stand in for it.
public protocol Tunnel: Sendable {
    /// This Mac's public key, for the phone to find it. `secret` has 32 random bytes.
    func id(secret: Data) throws -> String
    /// Lets these phones, and no others, through to `server`, a port on this Mac.
    func open(secret: Data, phones: Set<String>, server: Int) async throws
    func close() async
    /// The way back to the phone, if something that comes from this port on this Mac came through here.
    func back(from source: Int) -> PhoneAddress?
}

/// Lets the saved phones reach this Mac from anywhere, each of them only if the person at the Mac allows it.
/// Pairing asks for that.
///
/// The tunnel only carries what the two say to each other anyway. That stays encrypted with the keys
/// from pairing, and the server still refuses everyone else.
@MainActor @Observable
public final class AnywhereModel {
    /// About the phone in use.
    public enum State: Equatable, Sendable {
        case off
        /// On, but the two have not told each other how to find them. They do so at home.
        case waitingForPhone
        case ready
        case failed
    }

    public private(set) var state = State.off
    /// Whether the phone in use may do it.
    public private(set) var isOn = false

    /// How one phone comes here.
    private struct Way: Codable, Equatable {
        /// The phone's key in iroh, once it has said it.
        var id: String?
        var isAllowed = false
        /// Whether the phone has heard the way to this Mac. If not, it cannot come from outside.
        var isTold = false
    }

    /// Never shown to anyone. The keys only help to find each other.
    private struct Keys: Codable {
        var secret: Data
        var ways: [String: Way]?

        /// Earlier versions knew one phone.
        private(set) var phone: String?
        private(set) var paired: Fingerprint?
        private(set) var isToldToPhone: Bool?

        init(secret: Data) {
            self.secret = secret
            ways = [:]
        }

        mutating func moveIn(isAllowed: Bool) {
            guard ways == nil else { return }
            ways = [:]
            if let paired {
                ways?[paired.description] = Way(id: phone, isAllowed: isAllowed, isTold: isToldToPhone == true)
            }
            (phone, paired, isToldToPhone) = (nil, nil, nil)
        }
    }

    private struct Opened: Equatable {
        let phones: Set<String>
        let server: Int
    }

    private static let item = "anywhere"
    /// Only read for what an earlier version has left.
    private static let key = "isReachableFromAnywhere"
    private let tunnel: any Tunnel
    private let live: LivePhone
    private let turns: PhoneTurns?
    private let store: any SecretStore
    private let defaults: UserDefaults
    private let phones: @MainActor () -> [PairedPhone]
    private let logger = Logger(subsystem: AppInfo.name, category: "anywhere")
    private var server: Int?
    private var opened: Opened?
    private var hasFailed = false
    private var following: Task<Void, Never>?
    private var change: Task<Void, Never>?

    /// `phones` are the saved ones, with the one in use first. `turns` leads to those that wait.
    public init(
        tunnel: any Tunnel, live: LivePhone, turns: PhoneTurns? = nil, store: any SecretStore,
        defaults: UserDefaults = .standard, phones: @escaping @MainActor () -> [PairedPhone]
    ) {
        self.tunnel = tunnel
        self.live = live
        self.turns = turns
        self.store = store
        self.defaults = defaults
        self.phones = phones
        live.throughTunnel { tunnel.back(from: $0) }
        let events = live.events()
        following = Task { [weak self] in
            for await event in events {
                if case .anywhere(let id) = event, let phone = self?.current { self?.heard(id, from: phone) }
            }
        }
    }

    private var current: Fingerprint? { phones().first?.fingerprint }

    /// For the phone in use.
    public func turn(on isOn: Bool) {
        guard let current else { return }
        edit(current) { $0.isAllowed = isOn }
        tell(current)
        update()
    }

    /// Call when a phone was paired just now, with what the person at the Mac has answered.
    public func paired(isAllowed: Bool) {
        guard let current else { return }
        edit(current) { way in
            // It has forgotten what it knew, or never knew it. It hears of it when it says hello.
            way = Way(id: nil, isAllowed: isAllowed, isTold: false)
        }
        update()
    }

    /// Call whenever the server listens at another port, or not at all.
    public func serverChanged(to port: Int?) {
        server = port
        update()
    }

    /// Call when a phone was paired or removed, or when another one is in use.
    public func phonesChanged() {
        let saved = Set(phones().map(\.fingerprint.description))
        if var keys = load(), let ways = keys.ways, !saved.isSuperset(of: ways.keys) {
            keys.ways = ways.filter { saved.contains($0.key) }
            save(keys)
        }
        update()
    }

    /// A phone has said how to find it. That may also be one that waits.
    public func heard(_ id: String, from phone: Fingerprint) {
        guard phones().contains(where: { $0.fingerprint == phone }) else { return }
        edit(phone) { $0.id = id }
        tell(phone)
        update()
    }

    private func tell(_ phone: Fingerprint) {
        guard let keys = load(), let way = keys.ways?[phone.description] else { return }
        let id = way.isAllowed ? try? tunnel.id(secret: keys.secret) : nil
        // Away from home, the phone keeps what it heard last.
        let isHeard = phone == current ? live.sayAnywhere(id: id) : turns?.sayAnywhere(id: id, to: phone) ?? false
        if isHeard { edit(phone) { $0.isTold = id != nil } }
    }

    private func update() {
        let ways = load()?.ways ?? [:]
        isOn = current.flatMap { ways[$0.description] }?.isAllowed == true
        let wanted = server.map { server in
            Opened(phones: Set(ways.values.filter(\.isAllowed).compactMap(\.id)), server: server)
        }
        let earlier = change
        change = Task {
            // One change at a time, so that two tunnels are never open at once.
            await earlier?.value
            await open(wanted?.phones.isEmpty == true ? nil : wanted)
            state = now()
        }
    }

    /// Leaves the tunnel alone if nothing has changed, because a phone may be coming through it right now.
    private func open(_ wanted: Opened?) async {
        guard wanted != opened || hasFailed else { return }
        await tunnel.close()
        opened = wanted
        hasFailed = false
        guard let wanted, let secret = load()?.secret else { return }
        do {
            try await tunnel.open(secret: secret, phones: wanted.phones, server: wanted.server)
        } catch {
            logger.error("Could not open the way from anywhere: \(error)")
            hasFailed = true
        }
    }

    private func now() -> State {
        guard server != nil, let way = current.flatMap({ load()?.ways?[$0.description] }), way.isAllowed
        else { return .off }
        guard let id = way.id, way.isTold else { return .waitingForPhone }
        if hasFailed { return .failed }
        // Known already, but the tunnel for it is only about to open.
        return opened?.phones.contains(id) == true ? .ready : .waitingForPhone
    }

    private func edit(_ phone: Fingerprint, _ edit: (inout Way) -> Void) {
        guard var keys = load() ?? fresh() else { return }
        let before = keys.ways?[phone.description]
        var way = before ?? Way()
        edit(&way)
        guard way != before else { return }
        keys.ways?[phone.description] = way
        save(keys)
    }

    private func load() -> Keys? {
        do {
            guard var keys = try store.read(Self.item).map({ try JSONDecoder().decode(Keys.self, from: $0) })
            else { return nil }
            keys.moveIn(isAllowed: defaults.bool(forKey: Self.key))
            return keys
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
