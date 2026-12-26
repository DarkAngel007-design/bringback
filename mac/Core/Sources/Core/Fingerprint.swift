import Crypto

/// Identifies a device by its public key: the SHA-256 of the key in its standard encoding.
///
/// This is what the two devices save when they pair. It is safe to show and to log.
public struct Fingerprint: Hashable, Sendable, CustomStringConvertible {
    private let bytes: [UInt8]

    /// `publicKey` is the key in SubjectPublicKeyInfo form, the way certificates store it.
    init(publicKey: some Sequence<UInt8>) {
        bytes = Array(SHA256.hash(data: Array(publicKey)))
    }

    /// Reads the 64 lowercase hex digits that `description` writes. Anything else is refused.
    public init?(hex: String) {
        let digits = Array(hex.utf8)
        guard digits.count == 64 else { return nil }
        var bytes: [UInt8] = []
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = Self.value(of: digits[index]), let low = Self.value(of: digits[index + 1]) else {
                return nil
            }
            bytes.append(high << 4 | low)
        }
        self.bytes = bytes
    }

    public var description: String {
        let digits = Array("0123456789abcdef")
        return String(bytes.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] })
    }

    private static func value(of digit: UInt8) -> UInt8? {
        switch digit {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): digit - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): digit - UInt8(ascii: "a") + 10
        default: nil
        }
    }
}
