import Crypto
import Foundation

/// The one-time secret in the QR code. It proves that the phone saw this Mac's screen.
struct PairingSecret: Sendable {
    let hex: String
    private let bytes: SymmetricKey

    init() {
        self.init(bytes: SymmetricKey(size: .bits128))
    }

    private init(bytes: SymmetricKey) {
        self.bytes = bytes
        hex = bytes.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
    }

    init?(hex: String) {
        guard let bytes = [UInt8](hexDigits: hex), bytes.count == 16 else { return nil }
        self.init(bytes: SymmetricKey(data: bytes))
    }

    /// Compares hashes, so the time it takes says nothing about how close a guess was.
    func matches(_ guess: String) -> Bool {
        SHA256.hash(data: Data(hex.utf8)) == SHA256.hash(data: Data(guess.utf8))
    }

    /// The six digits both screens show. `protocol/examples/pairing-codes.json` has examples that
    /// every language must agree on.
    func code(mac: Fingerprint, phone: Fingerprint) -> String {
        let message = Array("bringback pairing v1".utf8) + mac.bytes + phone.bytes
        let hash = HMAC<SHA256>.authenticationCode(for: message, using: bytes)
        let number = hash.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return String(format: "%06llu", number % 1_000_000)
    }
}
