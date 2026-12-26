import Crypto
import Foundation
import NIOSSL
import SwiftASN1
import X509

/// This device's permanent key, and the certificate that presents it to the other device.
///
/// The certificate is signed by its own key. Nobody checks who issued it, because trust comes
/// from the saved fingerprint and not from an authority.
public struct DeviceIdentity: Sendable {
    public let fingerprint: Fingerprint
    public let certificateDER: [UInt8]
    let certificate: NIOSSLCertificate
    let privateKey: NIOSSLPrivateKey

    /// Makes a new identity. Doing this again means pairing again.
    public static func generate() throws -> DeviceIdentity {
        try DeviceIdentity(key: P256.Signing.PrivateKey())
    }

    /// Loads this Mac's identity, or makes and saves one the first time.
    ///
    /// If the store cannot be read, this throws. Making a new key instead would silently break
    /// the pairing.
    public static func loadOrCreate(in store: any SecretStore) throws -> DeviceIdentity {
        let item = "device-key"
        if let saved = try store.read(item) {
            return try DeviceIdentity(key: P256.Signing.PrivateKey(rawRepresentation: saved))
        }
        let key = P256.Signing.PrivateKey()
        try store.write(item, key.rawRepresentation)
        return try DeviceIdentity(key: key)
    }

    init(key: P256.Signing.PrivateKey, now: Date = Date()) throws {
        let name = try DistinguishedName { CommonName("\(AppInfo.name) device") }
        let certificate = try Certificate(
            version: .v3,
            serialNumber: Certificate.SerialNumber(),
            publicKey: .init(key.publicKey),
            // A day of slack, for a device whose clock is slightly behind.
            notValidBefore: now.addingTimeInterval(-86_400),
            notValidAfter: now.addingTimeInterval(20 * 365 * 86_400),
            issuer: name,
            subject: name,
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
            },
            issuerPrivateKey: .init(key)
        )
        var serializer = DER.Serializer()
        try serializer.serialize(certificate)
        certificateDER = serializer.serializedBytes
        self.certificate = try NIOSSLCertificate(bytes: certificateDER, format: .der)
        privateKey = try NIOSSLPrivateKey(bytes: Array(key.derRepresentation), format: .der)
        fingerprint = Fingerprint(publicKey: key.publicKey.derRepresentation)
    }
}
