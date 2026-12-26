// Lets a script drive Core's secure link. One command per line in, one JSON object per line out.
//
//   trust <fingerprint>          accept this device
//   forget <fingerprint>         stop accepting it
//   serve                        start the server and report its port
//   call <port> <fingerprint>    connect to a device on this Mac and say hello
import Core
import Foundation

final class TrustedDevices: @unchecked Sendable {
    private let lock = NSLock()
    private var devices: Set<Fingerprint> = []

    func contains(_ device: Fingerprint) -> Bool { lock.withLock { devices.contains(device) } }
    func add(_ device: Fingerprint) { lock.withLock { _ = devices.insert(device) } }
    func remove(_ device: Fingerprint) { lock.withLock { _ = devices.remove(device) } }
}

func report(_ values: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: values, options: .sortedKeys)
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

let identity = try DeviceIdentity.generate()
let trusted = TrustedDevices()
let server = LinkServer(
    identity: identity,
    log: { FileHandle.standardError.write(Data("\($0)\n".utf8)) },
    isTrusted: { trusted.contains($0) }
)
try report([
    "fingerprint": identity.fingerprint.description,
    "certificate": Data(identity.certificateDER).base64EncodedString()
])

while let line = readLine() {
    let words = line.split(separator: " ").map(String.init)
    let device = words.last.flatMap(Fingerprint.init(hex:))
    switch (words.first, device) {
    case ("trust", let device?):
        trusted.add(device)
        try report(["ok": true])
    case ("forget", let device?):
        trusted.remove(device)
        try report(["ok": true])
    case ("serve", _):
        try report(["port": try await server.start()])
    case ("call", let device?):
        do {
            let port = words.count == 3 ? Int(words[1]) ?? 0 : 0
            let response = try await LinkClient(identity: identity)
                .get("/v1/hello", host: "127.0.0.1", port: port, expecting: device)
            try report(["status": response.status, "body": response.body])
        } catch {
            try report(["error": "\(error)"])
        }
    default:
        try report(["error": "unknown command"])
    }
}
