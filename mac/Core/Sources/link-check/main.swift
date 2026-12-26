// Lets a script drive Core. One command per line in, one JSON object per line out.
//
//   trust <fingerprint>          accept this phone, without pairing
//   forget                       stop accepting any phone
//   phone                        say which phone is trusted
//   serve                        start the main server and report its port
//   call <port> <fingerprint>    connect to a device on this Mac and say hello
//   pair <seconds>               start pairing and report the text of the QR code
//   event                        wait for the next thing pairing would show the person
//   confirm                      the person says the digits match
//   decline                      the person says they do not
//
// Everything is kept in memory, so it never touches the Keychain.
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

let log: @Sendable (String) -> Void = { FileHandle.standardError.write(Data("\($0)\n".utf8)) }
let identity = try DeviceIdentity.generate()
let phones = try PairedPhones(store: MemoryStore())
let server = LinkServer(identity: identity, log: log, isTrusted: { phones.contains($0) })
var session: PairingSession?

try report([
    "fingerprint": identity.fingerprint.description,
    "certificate": Data(identity.certificateDER).base64EncodedString()
])

@MainActor func run(_ words: [String]) async throws -> [String: Any] {
    let device = words.last.flatMap(Fingerprint.init(hex:))
    switch (words.first, device) {
    case ("trust", let device?):
        try phones.replace(with: PairedPhone(fingerprint: device, name: "Trusted by a test"))
    case ("forget", _):
        try phones.removeAll()
    case ("phone", _):
        return ["key": phones.current?.fingerprint.description ?? "", "name": phones.current?.name ?? ""]
    case ("serve", _):
        return ["port": try await server.start()]
    case ("call", let device?):
        let port = words.count == 3 ? Int(words[1]) ?? 0 : 0
        let response = try await LinkClient(identity: identity)
            .get("/v1/hello", host: "127.0.0.1", port: port, expecting: device)
        return ["status": response.status, "body": response.body]
    case ("pair", _):
        let seconds = words.last.flatMap(Double.init) ?? 120
        let new = PairingSession(identity: identity, phones: phones, lifetime: .seconds(seconds), log: log)
        session = new
        let offer = try await new.open(hosts: ["127.0.0.1"], bindTo: "127.0.0.1")
        return ["qr": String(data: try offer.qrContent(), encoding: .utf8) ?? ""]
    case ("event", _):
        guard let session else { return describe(nil) }
        for await event in session.events { return describe(event) }
        return describe(nil)
    case ("confirm", _):
        try await session?.confirm()
    case ("decline", _):
        await session?.decline()
    default:
        return ["error": "unknown command"]
    }
    return ["ok": true]
}

while let line = readLine() {
    do {
        try report(try await run(line.split(separator: " ").map(String.init)))
    } catch {
        try report(["error": "\(error)"])
    }
}
