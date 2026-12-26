import Core
import Foundation
import Network

/// Where a phone can be reached right now.
public struct PhoneAddress: Equatable, Sendable {
    public let host: String
    public let port: Int

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }
}

public enum PhoneSighting: Equatable, Sendable {
    case found(PhoneAddress)
    case lost
    /// macOS does not let us look at the local network. The person has to allow it.
    case notAllowed
}

/// Looks for the paired phone. Replaced in tests.
public protocol PhoneFinder: Sendable {
    func look(for phone: Fingerprint) -> AsyncStream<PhoneSighting>
}

/// Finds the phone on the local network with Bonjour.
///
/// The phone announces itself with the start of its key fingerprint. Anyone can announce anything,
/// so this is only a hint about where to connect. The secure link then checks the whole key.
public struct BonjourFinder: PhoneFinder {
    public static let service = "_bringback._tcp"
    /// Enough to tell phones apart, without announcing the whole fingerprint.
    static let hintLength = 16

    public init() {}

    public func look(for phone: Fingerprint) -> AsyncStream<PhoneSighting> {
        let hint = String(phone.description.prefix(Self.hintLength))
        return AsyncStream { sightings in
            let queue = DispatchQueue(label: "phone finder")
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.service, domain: nil), using: .tcp)
            browser.stateUpdateHandler = { state in
                if case .waiting(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))) = state {
                    sightings.yield(.notAllowed)
                }
            }
            browser.browseResultsChangedHandler = { results, _ in
                let match = results.first { result in
                    guard case .bonjour(let record) = result.metadata else { return false }
                    return record["id"] == hint
                }
                guard let match else {
                    sightings.yield(.lost)
                    return
                }
                Self.resolve(match.endpoint, on: queue) { address in
                    sightings.yield(address.map(PhoneSighting.found) ?? .lost)
                }
            }
            sightings.onTermination = { _ in browser.cancel() }
            browser.start(queue: queue)
        }
    }

    /// Turns the announced name into an address, by opening a connection and hanging up again.
    private static func resolve(
        _ endpoint: NWEndpoint, on queue: DispatchQueue, then: @escaping @Sendable (PhoneAddress?) -> Void
    ) {
        let options = NWProtocolTCP.Options()
        options.connectionTimeout = 5
        let parameters = NWParameters(tls: nil, tcp: options)
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: parameters)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if case .hostPort(.ipv4(let host), let port) = connection.currentPath?.remoteEndpoint {
                    let address = host.rawValue.map(String.init).joined(separator: ".")
                    then(PhoneAddress(host: address, port: Int(port.rawValue)))
                } else {
                    then(nil)
                }
                connection.cancel()
            case .failed, .waiting:
                then(nil)
                connection.cancel()
            case .cancelled:
                // Breaks the cycle between the connection and this closure.
                connection.stateUpdateHandler = nil
            default: break
            }
        }
        connection.start(queue: queue)
    }
}
