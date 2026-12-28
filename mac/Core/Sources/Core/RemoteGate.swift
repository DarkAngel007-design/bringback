import Crypto
import Foundation

/// What the phone may do on this Mac. There is no way to run anything else.
public enum RemoteAction: Equatable, Sendable {
    case status, lock
    case awake(Bool)
    /// From 0 to 100.
    case volume(Int)
    /// Whether this Mac watches itself while it is locked.
    case watch(Bool)
    /// The phone has unlocked this Mac, and its person wants it to stay so. For control only.
    case keepUnlocked
    /// Whether the displays of this Mac are black for everybody in the room. For control only.
    case curtain(Bool)
}

public struct RemoteStatus: Equatable, Sendable {
    public enum Watch: String, Sendable {
        case active = "on"
        case off
        /// The camera has to be allowed at this Mac first.
        case notAllowed = "not_allowed"
    }

    /// Nil if the speakers have no volume to set.
    public let volume: Int?
    public let isAwake: Bool
    /// Whether this Mac shows its lock screen.
    public let isLocked: Bool
    public let watch: Watch
    /// Whether its displays are black, although the phone sees everything.
    public let isCovered: Bool

    public init(
        volume: Int?, isAwake: Bool, isLocked: Bool = false, watch: Watch = .off, isCovered: Bool = false
    ) {
        self.isCovered = isCovered
        self.watch = watch
        self.volume = volume
        self.isAwake = isAwake
        self.isLocked = isLocked
    }
}

/// What an open gate is good for. Each has a key of its own on the phone.
public enum RemotePurpose: String, Sendable {
    /// Lock, volume, sleep, and the agent's plans.
    case remote
    /// See the screen, move the pointer and type. The phone's key for it needs a finger, and no PIN will do.
    case control

    var item: String { "\(rawValue)-key" }

    /// Closed after this long without a command. Whoever reads something on the screen does not move for a while.
    var patience: TimeInterval { self == .remote ? 120 : 300 }
}

/// Decides whether the paired phone may control this Mac right now.
///
/// Being paired is not enough. The phone also has to sign something new with a key that works only
/// right after its person has unlocked it, with a finger or the PIN. That opens the remote for a
/// short time, and this Mac closes it again by itself.
public actor RemoteGate {
    /// What the gate needs from the app.
    public struct Hooks: Sendable {
        let ask: @Sendable () async -> Bool
        let act: @Sendable (RemoteAction) async -> RemoteStatus
        let openUntil: @Sendable (Date?) async -> Void

        /// `ask` asks the person at this Mac. `openUntil` is told whenever the remote opens, goes on or closes.
        public init(
            ask: @escaping @Sendable () async -> Bool,
            act: @escaping @Sendable (RemoteAction) async -> RemoteStatus,
            openUntil: @escaping @Sendable (Date?) async -> Void
        ) {
            self.ask = ask
            self.act = act
            self.openUntil = openUntil
        }
    }

    private struct Allowed: Codable, Equatable {
        let phone: Fingerprint
        let key: Data
    }

    private struct Nonce {
        let value: String
        let phone: Fingerprint
        let end: Date
    }

    private struct Session {
        let phone: Fingerprint
        let token: [UInt8]
        var end: Date
    }

    private let purpose: RemotePurpose
    private let store: any SecretStore
    private let hooks: Hooks
    private let log: @Sendable (String) -> Void
    private let now: @Sendable () -> Date
    /// At most one key for each phone.
    private var allowed: [Allowed] = []
    private var isLoaded = false
    private var isAsking = false
    private var nonce: Nonce?
    private var session: Session?

    public init(
        store: any SecretStore, purpose: RemotePurpose = .remote, hooks: Hooks,
        log: @escaping @Sendable (String) -> Void = { _ in }, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.purpose = purpose
        self.hooks = hooks
        self.log = log
        self.now = now
    }

    private func key(of phone: Fingerprint) -> Data? { allowed.first { $0.phone == phone }?.key }

    /// Whether this phone may open the remote.
    public func allows(_ phone: Fingerprint) -> Bool {
        load()
        return key(of: phone) != nil
    }

    /// Forgets the keys of all other phones. Only the one `inUse` may have it open.
    public func keepOnly(_ phones: Set<Fingerprint>, inUse phone: Fingerprint?) async throws {
        load()
        if let session, session.phone != phone { await close() }
        try save(allowed.filter { phones.contains($0.phone) })
    }

    /// This phone may not open it any more, until the person here allows it again.
    public func turnOff(_ phone: Fingerprint) async throws {
        load()
        // Closed first, so that a Keychain that says no does not leave the remote open.
        nonce = nil
        if session?.phone == phone { await close() }
        try save(allowed.filter { $0.phone != phone })
    }

    private func save(_ new: [Allowed]) throws {
        guard new != allowed else { return }
        // What must not be used any more is gone at once, whatever the Keychain says.
        allowed = allowed.filter(new.contains)
        if new.isEmpty {
            try store.remove(purpose.item)
        } else {
            try store.write(purpose.item, JSONEncoder().encode(new))
        }
        allowed = new
    }

    func answer(_ json: Data?, from phone: Fingerprint, mac: Fingerprint) async -> LinkReply {
        guard let json, let message = RemoteMessage(json: json) else { return LinkReply(status: 400) }
        load()
        switch message {
        case .hello:
            return idle(phone)
        case .enroll(let key):
            return await enroll(key, for: phone)
        case .open(let answered, let signature):
            return await open(answered, signature, from: phone, mac: mac)
        case .command(let token, let action):
            return await obey(action, token, from: phone)
        }
    }

    private func load() {
        guard !isLoaded else { return }
        do {
            allowed = try store.read(purpose.item).map { json in
                // Earlier versions had only one phone, and no list.
                if let one = try? JSONDecoder().decode(Allowed.self, from: json) { return [one] }
                return try JSONDecoder().decode([Allowed].self, from: json)
            } ?? []
            isLoaded = true
        } catch {
            // Stays off, and the next question tries again.
            log("Could not read the key of the remote: \(error)")
        }
    }

    private func enroll(_ key: Data, for phone: Fingerprint) async -> LinkReply {
        if self.key(of: phone) == key { return idle(phone) }
        guard !isAsking else { return reply(["state": "refused"]) }
        isAsking = true
        let isWelcome = await hooks.ask()
        isAsking = false
        guard isWelcome else { return reply(["state": "refused"]) }
        do {
            try save(allowed.filter { $0.phone != phone } + [Allowed(phone: phone, key: key)])
            await close()
        } catch {
            log("Could not save the key of the remote: \(error)")
            return reply(["state": "off"])
        }
        return idle(phone)
    }

    private func open(
        _ answered: String, _ signature: Data, from phone: Fingerprint, mac: Fingerprint
    ) async -> LinkReply {
        let expected = nonce
        // It works once, also if the signature is wrong.
        nonce = nil
        guard let saved = key(of: phone), let expected, expected.phone == phone, expected.value == answered,
              now() < expected.end, let key = try? P256.Signing.PublicKey(derRepresentation: saved),
              let signed = try? P256.Signing.ECDSASignature(derRepresentation: signature),
              key.isValidSignature(signed, for: Self.proof(purpose, mac: mac, nonce: answered))
        else {
            log("Refused to open the remote")
            return idle(phone)
        }
        let token = Self.random()
        session = Session(phone: phone, token: Array(token.utf8), end: now().addingTimeInterval(purpose.patience))
        await hooks.openUntil(session?.end)
        return await status(after: .status, extra: ["token": token])
    }

    private func obey(_ action: RemoteAction?, _ token: String, from phone: Fingerprint) async -> LinkReply {
        guard await admits(token, from: phone, isUse: false) else {
            if let end = session?.end, now() >= end { await close() }
            return idle(phone)
        }
        guard let action else {
            await close()
            return idle(phone)
        }
        session?.end = now().addingTimeInterval(purpose.patience)
        await hooks.openUntil(session?.end)
        return await status(after: action)
    }

    /// Whether this token belongs to the open remote of this phone. With `isUse`, it stays open longer.
    public func admits(_ token: String, from phone: Fingerprint, isUse: Bool) async -> Bool {
        load()
        guard let open = session, open.phone == phone, key(of: phone) != nil, now() < open.end,
              // Takes equally long for every wrong token.
              SHA256.hash(data: Array(token.utf8)) == SHA256.hash(data: open.token)
        else { return false }
        if isUse {
            session?.end = now().addingTimeInterval(purpose.patience)
            await hooks.openUntil(session?.end)
        }
        return true
    }

    private func close() async {
        guard session != nil else { return }
        session = nil
        await hooks.openUntil(nil)
    }

    private func status(after action: RemoteAction, extra: [String: Any] = [:]) async -> LinkReply {
        let status = await hooks.act(action)
        var body: [String: Any] = ["state": "open", "seconds": Int(purpose.patience), "awake": status.isAwake]
        if purpose == .control, status.isLocked { body["locked"] = true }
        if purpose == .control, status.isCovered { body["curtain"] = true }
        if purpose == .remote { body["guard"] = status.watch.rawValue }
        if let volume = status.volume { body["volume"] = min(max(volume, 0), 100) }
        return reply(body.merging(extra) { $1 })
    }

    /// Not open. If this phone may open it, it gets something new to sign.
    private func idle(_ phone: Fingerprint) -> LinkReply {
        guard key(of: phone) != nil else { return reply(["state": "off"]) }
        let new = Self.random()
        nonce = Nonce(value: new, phone: phone, end: now().addingTimeInterval(purpose.patience))
        return reply(["state": "ready", "nonce": new])
    }

    private func reply(_ body: [String: Any]) -> LinkReply {
        LinkReply(status: 200, json: [
            "v": 1, "type": "remote.reply", "id": "msg_" + UUID().uuidString.lowercased(), "body": body
        ])
    }

    /// Names this Mac, so that another one cannot pass the answer on.
    static func proof(_ purpose: RemotePurpose = .remote, mac: Fingerprint, nonce: String) -> Data {
        Data("bringback \(purpose.rawValue) 1\n\(mac)\n\(nonce)".utf8)
    }

    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }
}

/// What the phone says. See `protocol/schemas/remote.*`.
enum RemoteMessage: Equatable {
    case hello
    case enroll(Data)
    case open(nonce: String, signature: Data)
    /// Without an action, the phone closes the remote.
    case command(token: String, RemoteAction?)

    /// Refuses anything the schemas refuse.
    init?(json: Data) {
        guard let object = MessageText.object(json),
              Set(object.keys) == ["v", "type", "id", "body"], object["v"] as? Int == 1,
              let id = object["id"] as? String, FileOffer.isID(id, prefix: "msg_"),
              let body = object["body"] as? [String: Any]
        else { return nil }
        let keys = Set(body.keys)
        switch object["type"] as? String {
        case "remote.hello" where keys.isEmpty:
            self = .hello
        case "remote.enroll" where keys == ["key"]:
            guard let key = Self.data(body["key"]), (try? P256.Signing.PublicKey(derRepresentation: key)) != nil
            else { return nil }
            self = .enroll(key)
        case "remote.open" where keys == ["nonce", "signature"]:
            guard let nonce = Self.hex(body["nonce"]), let signature = Self.data(body["signature"]) else { return nil }
            self = .open(nonce: nonce, signature: signature)
        case "remote.command" where keys.isSubset(of: ["token", "action", "value"]):
            guard let token = Self.hex(body["token"]), let action = body["action"] as? String else { return nil }
            let value = body["value"] as? Int
            switch (action, body["value"] == nil) {
            case ("close", true): self = .command(token: token, nil)
            case ("status", true): self = .command(token: token, .status)
            case ("lock", true): self = .command(token: token, .lock)
            case ("awake_on", true): self = .command(token: token, .awake(true))
            case ("awake_off", true): self = .command(token: token, .awake(false))
            case ("keep_unlocked", true): self = .command(token: token, .keepUnlocked)
            case ("curtain_on", true): self = .command(token: token, .curtain(true))
            case ("curtain_off", true): self = .command(token: token, .curtain(false))
            case ("guard_on", true): self = .command(token: token, .watch(true))
            case ("guard_off", true): self = .command(token: token, .watch(false))
            case ("volume", false):
                guard let value, (0...100).contains(value) else { return nil }
                self = .command(token: token, .volume(value))
            default: return nil
            }
        default:
            return nil
        }
    }

    private static func hex(_ value: Any?) -> String? {
        (value as? String).flatMap { Fingerprint(hex: $0) == nil ? nil : $0 }
    }

    private static func data(_ value: Any?) -> Data? {
        (value as? String).flatMap { (60...200).contains($0.utf8.count) ? Data(base64Encoded: $0) : nil }
    }
}
