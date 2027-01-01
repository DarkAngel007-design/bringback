// Lets a script drive Core. One command per line in, one JSON object per line out.
//
//   trust <fingerprint>          accept this phone, without pairing
//   forget                       stop accepting any phone
//   phone                        say which phone is trusted
//   receive <free> <folder>      take files into this folder. free is the space to report, or real
//   serve                        start the main server and report its port
//   send <port> <fingerprint> <path>   send a file to a device on this Mac
//   watch                        tell everything as it happens, instead of one by one
//   live                         wait for the next thing the phone says on its open line
//   remote [yes|no]              what the remote did, or whether the person lets a phone be one
//   remote-off                   forget the phone as a remote
//   anywhere <id>|off            let the phone with this key in iroh come from anywhere
//   job <state>|none [step]      what the agent is doing
//   text                         wait for text from the phone
//   say <text>                   put text into the phone's clipboard
//   unpair                       tell the phone that it is not paired any more, and forget it
//   deliver <path>               send a file to the phone, to where its open line comes from
//   call <port> <fingerprint>    connect to a device on this Mac and say hello
//   find <fingerprint>           look for this phone on the network and report its address
//   announce <port>              announce this Mac on the network, until the program ends
//   microphone <seconds>         be a phone that is the microphone of this Mac, and report what apps hear. It needs the
//                                driver, and really changes the microphone of this Mac for that long
//   voice <seconds>              the same, without changing the microphone of this Mac
//   memory                       the most memory this program has used, in MB
//   pair <seconds>               start pairing and report the text of the QR code
//   event                        wait for the next thing pairing would show the person
//   confirm                      the person says the digits match
//   decline                      the person says they do not
//
// Everything is kept in memory, so it never touches the Keychain.
import Anywhere
import AppModel
import Core
import Foundation

func report(_ values: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: values, options: .sortedKeys)
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

func describe(_ event: PairingSession.Event?) -> [String: Any] {
    switch event {
    case .compare(let name, let code): ["event": "compare", "name": name, "code": code]
    case .ended(.paired(let phone)): ["event": "paired", "name": phone.name]
    case .ended(let outcome): ["event": "\(outcome)"]
    case nil: ["event": "none"]
    }
}

@Sendable func tell(_ what: String, _ values: [String: Any]) {
    try? report(values.merging(["watched": what]) { $1 })
}

func describe(live event: LivePhone.Event) -> [String: Any] {
    switch event {
    case .here(let address): ["event": "here", "port": address.port]
    case .gone: ["event": "gone"]
    case .drag(.dragStarted(let drag)):
        ["event": "start", "id": drag.id, "name": drag.name, "count": drag.count, "preview": drag.preview?.count ?? 0]
    case .drag(.dragMoved(let id, let across, let out)): ["event": "move", "id": id, "across": across, "out": out]
    case .drag(.dragEnded(let id, let dropped)): ["event": "end", "id": id, "dropped": dropped]
    case .unpaired: ["event": "unpaired"]
    case .anywhere(let id): ["event": "anywhere", "id": id]
    case .battery(let battery): ["event": "battery", "level": battery.level, "charging": battery.isCharging]
    case .input(let token, let input): ["event": "input", "token": token, "did": "\(input)"]
    case .drag(.ready), .drag(.unpaired), .drag(.anywhere), .drag(.battery), .drag(.input),
         .drag(.take): ["event": "none"]
    }
}

nonisolated(unsafe) var server: LinkServer?

@MainActor func start() async throws -> Int {
    let new = makeServer()
    server = new
    Task {
        for await event in turns.events {
            // As the app does it.
            guard case .take(let phone) = event, (try? phones.use(phone)) == true else { continue }
            turns.changed()
            await new.hangUpAll()
        }
    }
    return try await new.start()
}

let log: @Sendable (String) -> Void = { FileHandle.standardError.write(Data("\($0)\n".utf8)) }
let identity = try DeviceIdentity.generate()
let phones = try PairedPhones(store: MemoryStore())
var receiver: FileReceiver?
let live = LivePhone()
let liveEvents = live.events()
// Stands in for the person at the Mac and for its speakers.
let remoteLog = AsyncStream<String>.makeStream()
nonisolated(unsafe) var welcomesRemote = true
nonisolated(unsafe) var isMacMuted = false
let gate = RemoteGate(store: MemoryStore(), hooks: .init(
    ask: { welcomesRemote },
    act: { action in
        remoteLog.continuation.yield("\(action)")
        if case .mute(let isMuted) = action { isMacMuted = isMuted }
        let quick = RemoteStatus.Quick(mayPress: true, isMuted: isMacMuted, battery: .init(level: 82, isCharging: true))
        if case .volume(let volume) = action { return RemoteStatus(volume: volume, isAwake: false, quick: quick) }
        return RemoteStatus(
            volume: 30, isAwake: action == .awake(true), watch: action == .watch(true) ? .active : .off, quick: quick
        )
    },
    openUntil: { remoteLog.continuation.yield($0 == nil ? "closed" : "open") }
))
/// "mac-locked" shows a pretend lock screen. The password is "right".
nonisolated(unsafe) var isMacLocked = false
nonisolated(unsafe) var isCovered = false
@Sendable func pretendUnlock(_ password: UnlockPassword) -> UnlockResult {
    if password.text == "right" { isMacLocked = false }
    remoteLog.continuation.yield(isMacLocked ? "wrong password" : "unlocked")
    return isMacLocked ? .wrong : .unlocked
}
let controlGate = RemoteGate(store: MemoryStore(), purpose: .control, hooks: .init(
    ask: { welcomesRemote }, act: { action in
        if action == .keepUnlocked { remoteLog.continuation.yield("stays unlocked") }
        if case .curtain(let isOn) = action { isCovered = isOn }
        return RemoteStatus(volume: nil, isAwake: false, isLocked: isMacLocked, isCovered: isCovered)
    },
    openUntil: { remoteLog.continuation.yield($0 == nil ? "control closed" : "control open") }
))
let turns = PhoneTurns { phones.current?.fingerprint }
let desk = JobDesk(gate: gate, live: live) { plan, isApproved in
    remoteLog.continuation.yield("\(isApproved ? "approved" : "rejected") \(plan)")
    return true
}
let tunnel = IrohTunnel()
let tunnelSecret = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
var serverPort = 0
let (takenTexts, texts) = AsyncStream<SentText>.makeStream()
var announcement: AnyObject?
var session: PairingSession?

try report([
    "fingerprint": identity.fingerprint.description,
    "certificate": Data(identity.certificateDER).base64EncodedString()
])

let screens = Screens()
let displays = Displays()
let sounds = Sounds()

/// The phone's screen on this Mac, and the other way round.
@MainActor func runPictures(_ words: [String]) async throws -> [String: Any] {
    switch words.first {
    case "screen":
        // Asks for the phone's screen, "off" stops it, and without a word it says what has arrived.
        guard words.count > 1 else { return await screens.seen }
        let isWanted = words[1] == "on"
        try await screens.want(isWanted, file: words.count > 2 ? words[2] : nil)
        return ["ok": live.askForScreen(isWanted)]
    case "touch":
        // "touch down 0.5 0.5", "touch text Hello", "touch back"
        return ["ok": touchInput(words).map { live.touch($0) } ?? false]
    case "display":
        // "fake" sends a few bytes, "real" adds a display to this Mac, "main" shows its own, and "off" ends it.
        guard words.count > 1 else { return await displays.seen }
        await displays.want(words[1].replacingOccurrences(of: "want-", with: ""))
        // The phone's own wish to see this Mac needs no question.
        if words[1].hasPrefix("want-") { return ["ok": true] }
        return ["ok": live.askForDisplay(words[1] != "off")]
    default:
        return ["error": "unknown command"]
    }
}

@MainActor func makeServer() -> LinkServer {
    LinkServer(
        identity: identity, receiver: receiver, live: live, takeText: { texts.yield($0) }, remote: gate, jobs: desk,
        pictures: PictureDesk(
            takeScreen: { await screens.take($0) }, giveDisplay: { await displays.give($0) },
            control: controlGate, giveScreen: { await displays.give($0) }, desk: { try pretendDesk($0) },
            unlock: { pretendUnlock($0) }, giveSound: { await sounds.give($0) }, takeVoice: { await sounds.take($0) },
            snip: { request in
                let isReal = await displays.isReal
                return await pretendSnip(request, to: live.address, of: phones.current, isReal: isReal) {
                    remoteLog.continuation.yield($0)
                }
            }
        ),
        turns: turns, log: log, isTrusted: { phones.contains($0) }
    )
}

/// Several saved phones, one of them in use.
@MainActor func runTurns(_ words: [String]) async throws -> [String: Any] {
    guard words.first == "use", let device = words.last.flatMap(Fingerprint.init(hex:)) else {
        return ["keys": turns.waiting.map(\.description).sorted().joined(separator: " ")]
    }
    // As a click on a saved phone.
    try phones.use(device)
    turns.changed()
    await server?.hangUpAll()
    return ["ok": true]
}

@MainActor func run(_ words: [String]) async throws -> [String: Any] {
    let device = words.last.flatMap(Fingerprint.init(hex:))
    switch (words.first, device) {
    case ("trust", let device?):
        try phones.add(PairedPhone(fingerprint: device, name: "Trusted by a test"))
    case ("forget", _):
        try phones.removeAll()
    case ("phone", _):
        return ["key": phones.current?.fingerprint.description ?? "", "name": phones.current?.name ?? ""]
    case ("serve", _):
        serverPort = try await start()
        return ["port": serverPort]
    case ("receive", _):
        let folder = URL(filePath: words[2...].joined(separator: " "), directoryHint: .isDirectory)
        if let free = Int64(words[1]) {
            receiver = try FileReceiver(folder: folder, freeSpace: { _ in free }, log: log)
        } else {
            receiver = try FileReceiver(folder: folder, log: log)
        }
    case ("send", _):
        guard let port = Int(words[1]), let phone = Fingerprint(hex: words[2]) else { return ["error": "bad command"] }
        let path = words[3...].joined(separator: " ")
        let sender = FileSender(identity: identity, host: "127.0.0.1", port: port, expecting: phone)
        try await sender.send(URL(filePath: path))
    case ("call", let device?):
        let port = words.count == 3 ? Int(words[1]) ?? 0 : 0
        let response = try await LinkClient(identity: identity)
            .get("/v1/hello", host: "127.0.0.1", port: port, expecting: device)
        return ["status": response.status, "body": response.body]
    case ("find", let device?):
        for await sighting in BonjourFinder().look(for: device) {
            switch sighting {
            case .found(let address): return ["host": address.host, "port": address.port]
            case .notAllowed: return ["error": "macOS does not allow access to the local network"]
            case .lost: continue
            }
        }
        return ["error": "stopped looking"]
    case ("announce", _):
        let (results, send) = AsyncStream<Bool>.makeStream()
        let port = words.last.flatMap { Int($0) } ?? 0
        announcement = BonjourAnnouncer().announce(identity.fingerprint, port: port) { send.yield($0) }
        for await isAllowed in results { return ["allowed": isAllowed] }
    default:
        return try await runLive(words)
    }
    return ["ok": true]
}

/// What happens at the lock screen of the pretend Mac.
@MainActor func runLocked(_ words: [String]) async throws -> [String: Any] {
    // As if its person was back at the Mac.
    if words.first == "mac-unlocked" {
        (isMacLocked, isCovered) = (false, false)
        live.sayControl(isLocked: false, isCovered: false)
        return ["ok": true]
    }
    if words.first == "mac-locked" {
        isMacLocked = true
        live.sayControl(isLocked: true, isCovered: isCovered)
        return ["ok": true]
    }
    // "alert wrong_password /path/to/photo.jpg", as if somebody was at the Mac.
    guard let place = live.address, let phone = phones.current, words.count > 1,
          let what = GuardAlert.What(rawValue: words[1])
    else { return ["error": "no phone, or no such alert"] }
    let photo = words.count > 2 ? try Data(contentsOf: URL(filePath: words[2])) : nil
    let message = try GuardAlert(what, at: .now, photo: photo).message()
    try await LinkClient(identity: identity).send(alert: message, to: place, expecting: phone.fingerprint)
    return ["ok": true]
}

@MainActor func runLive(_ words: [String]) async throws -> [String: Any] {
    switch words.first {
    case "watch":
        // From now on, everything is told as it happens, next to the answers.
        Task.detached { for await event in liveEvents { tell("live", describe(live: event)) } }
        Task.detached { for await line in remoteLog.stream { tell("remote", ["did": line]) } }
        Task.detached {
            for await sent in takenTexts { tell("text", ["text": sent.text, "opens": sent.opens ? "yes" : "no"]) }
        }
    case "live":
        for await event in liveEvents { return describe(live: event) }
        return ["event": "none"]
    case "remote":
        // The next thing that the remote did. "remote no" makes the person refuse from now on.
        if words.count > 1 { welcomesRemote = words[1] == "yes"; break }
        for await line in remoteLog.stream { return ["did": line] }
    case "remote-off":
        try await gate.keepOnly([], inUse: nil)
    case "text":
        for await sent in takenTexts { return ["text": sent.text, "opens": sent.opens ? "yes" : "no"] }
    case "say":
        guard let place = live.address, let phone = phones.current,
              let text = SentText(words[1...].joined(separator: " "), opens: true)
        else { return ["error": "no phone, or no text"] }
        try await LinkClient(identity: identity).send(text, to: place, expecting: phone.fingerprint)
    case "unpair":
        guard let place = live.address, let phone = phones.current else { return ["error": "no phone"] }
        try await LinkClient(identity: identity).unpair(at: place, expecting: phone.fingerprint)
        try phones.removeAll()
    case "deliver":
        guard let place = live.address, let phone = phones.current else { return ["error": "no phone"] }
        let sender = FileSender(
            identity: identity, host: place.host, port: place.port, expecting: phone.fingerprint
        )
        try await sender.send(URL(filePath: words[1...].joined(separator: " ")))
    case "memory":
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return ["mb": usage.ru_maxrss / 1_000_000]
    default:
        return try await runJobs(words)
    }
    return ["ok": true]
}

@MainActor func runJobs(_ words: [String]) async throws -> [String: Any] {
    switch words.first {
    case "anywhere":
        // Lets the phone with this key in iroh through, and tells it so. "anywhere off" stops that.
        await tunnel.close()
        guard words[1] != "off" else { live.sayAnywhere(id: nil); break }
        try await tunnel.open(secret: tunnelSecret, phones: [words[1]], server: serverPort)
        live.throughTunnel { tunnel.back(from: $0) }
        let id = try tunnel.id(secret: tunnelSecret)
        live.sayAnywhere(id: id)
        return ["id": id]
    case "battery":
        return ["ok": live.askForBattery()]
    case "screen", "display", "touch":
        return try await runPictures(words)
    case "job":
        // job <state> [step]: the agent's job is at this point now. "job none" puts it away.
        let state = JobNews.State(rawValue: words[1])
        await desk.show(state.map {
            JobNews(
                job: "job_test", state: $0, step: words.count > 2 ? Int(words[2]) : nil,
                wish: "Make notes from the whiteboard", plan: $0 == .planning ? nil : "plan_test",
                steps: ["Read the text in 3 photos", "Write clean notes", "Make notes.pdf"],
                reason: "The photo is too dark", model: "qwen3.5:9b"
            )
        })
    default:
        return try await runPairing(words)
    }
    return ["ok": true]
}

@MainActor func runPairing(_ words: [String]) async throws -> [String: Any] {
    switch words.first {
    case "pair":
        let seconds = words.last.flatMap(Double.init) ?? 120
        let new = PairingSession(identity: identity, phones: phones, lifetime: .seconds(seconds), log: log)
        session = new
        let offer = try await new.open(hosts: ["127.0.0.1"], bindTo: "127.0.0.1")
        return ["qr": String(data: try offer.qrContent(), encoding: .utf8) ?? ""]
    case "event":
        guard let session else { return describe(nil) }
        for await event in session.events { return describe(event) }
        return describe(nil)
    case "confirm":
        try await session?.confirm()
    case "decline":
        await session?.decline()
    default:
        return ["error": "unknown command"]
    }
    return ["ok": true]
}

/// Waits elsewhere, because macOS needs the main thread to add a display.
func nextLine() async -> String? {
    await withCheckedContinuation { waiting in
        DispatchQueue.global().async { waiting.resume(returning: readLine()) }
    }
}

@MainActor func answer(_ words: [String]) async throws -> [String: Any] {
    if words.first == "desk" { hasManyApps = words.last == "many" }
    if words.first == "desk" { return ["ok": true] }
    if words.first == "sound" {
        guard words.count > 1 else { return await sounds.seen }
        await sounds.want(words[1])
        return ["ok": true]
    }
    if words.first == "voice" { return try await tryPlayer(seconds: words.last.flatMap(Double.init) ?? 2) }
    if words.first == "microphone" { return try await tryMicrophone(seconds: words.last.flatMap(Double.init) ?? 2) }
    if ["alert", "mac-locked", "mac-unlocked"].contains(words.first) { return try await runLocked(words) }
    return ["use", "waiting"].contains(words.first) ? try await runTurns(words) : try await run(words)
}

while let line = await nextLine() {
    do {
        try report(try await answer(line.split(separator: " ").map(String.init)))
    } catch {
        try report(["error": "\(error)"])
    }
}
