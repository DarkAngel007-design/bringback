import NIOSSL

/// Decides whether a device may connect. It is asked on every new connection, so removing a
/// device takes effect on its next attempt.
public typealias TrustCheck = @Sendable (Fingerprint) -> Bool

/// The TLS settings both directions share: TLS 1.3 only, both sides show a certificate, and the
/// saved fingerprint is the only thing that makes a certificate acceptable.
enum LinkTLS {
    /// Makes a fresh context for every connection on purpose. TLS can resume an earlier session
    /// without checking the key again, and a shared context would allow that for a removed device.
    static func serverHandler(identity: DeviceIdentity, isTrusted: @escaping TrustCheck) throws -> NIOSSLServerHandler {
        var configuration = TLSConfiguration.makeServerConfiguration(
            certificateChain: [.certificate(identity.certificate)],
            privateKey: .privateKey(identity.privateKey)
        )
        harden(&configuration)
        return NIOSSLServerHandler(
            context: try NIOSSLContext(configuration: configuration),
            customVerificationCallback: verifier(isTrusted)
        )
    }

    static func clientHandler(identity: DeviceIdentity, expecting: Fingerprint) throws -> NIOSSLClientHandler {
        var configuration = TLSConfiguration.makeClientConfiguration()
        configuration.certificateChain = [.certificate(identity.certificate)]
        configuration.privateKey = .privateKey(identity.privateKey)
        harden(&configuration)
        return try NIOSSLClientHandler(
            context: NIOSSLContext(configuration: configuration),
            serverHostname: nil,
            customVerificationCallback: verifier { $0 == expecting }
        )
    }

    private static func harden(_ configuration: inout TLSConfiguration) {
        configuration.minimumTLSVersion = .tlsv13
        configuration.applicationProtocols = ["http/1.1"]
        // Makes each side demand a certificate. `verifier` then replaces the usual check, and with
        // no trust roots nothing could pass that check by accident.
        configuration.certificateVerification = .noHostnameVerification
        configuration.trustRoots = .certificates([])
    }

    /// TLS itself proves that the other side holds the private key. This proves it is a key we know.
    private static func verifier(_ isTrusted: @escaping TrustCheck) -> NIOSSLCustomVerificationCallback {
        { certificates, result in
            guard let device = certificates.first.flatMap(Fingerprint.init(certificate:)), isTrusted(device) else {
                result.succeed(.failed)
                return
            }
            result.succeed(.certificateVerified)
        }
    }
}

extension Fingerprint {
    /// The key inside a certificate, or nil if it cannot be read.
    init?(certificate: NIOSSLCertificate) {
        guard let key = try? certificate.extractPublicKey().toSPKIBytes() else { return nil }
        self.init(publicKey: key)
    }
}
