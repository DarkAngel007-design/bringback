import Core
import Foundation
import dnssd

/// Tells the phone where this Mac is. Replaced in tests.
public protocol MacAnnouncer: Sendable {
    /// Announces until the returned value is released. `result` says whether macOS allowed it.
    func announce(_ mac: Fingerprint, port: Int, result: @escaping @Sendable (Bool) -> Void) -> AnyObject?
}

/// Announces with Bonjour, in the same way as the phone does. See decision 034.
public struct BonjourAnnouncer: MacAnnouncer {
    public init() {}

    public func announce(
        _ mac: Fingerprint, port: Int, result: @escaping @Sendable (Bool) -> Void
    ) -> AnyObject? {
        Registration(mac, port: port, result: result)
    }
}

private final class Registration {
    /// Kept alive for the callback, which only gets a plain pointer.
    private final class Listener {
        let result: @Sendable (Bool) -> Void
        init(_ result: @escaping @Sendable (Bool) -> Void) { self.result = result }
    }

    /// Unchecked, because it is handed over once and nothing else uses it afterwards.
    private struct Ending: @unchecked Sendable {
        let service: DNSServiceRef
        let listener: Unmanaged<Listener>
    }

    private var service: DNSServiceRef?
    private let listener: Unmanaged<Listener>

    init?(_ mac: Fingerprint, port: Int, result: @escaping @Sendable (Bool) -> Void) {
        listener = .passRetained(Listener(result))
        let key = mac.description
        // Without a name, macOS would announce the Mac's own, which often holds a person's name.
        let name = "mac-\(key.prefix(6))"
        let entry = Array("id=\(key.prefix(BonjourFinder.hintLength))".utf8)
        let record = [UInt8(entry.count)] + entry
        let status = DNSServiceRegister(
            &service, 0, 0, name, BonjourFinder.service, nil, nil, UInt16(port).bigEndian,
            UInt16(record.count), record,
            { _, _, error, _, _, _, context in
                guard let context else { return }
                let listener = Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue()
                listener.result(error == kDNSServiceErr_NoError)
            },
            listener.toOpaque()
        )
        guard status == kDNSServiceErr_NoError, let service else {
            listener.release()
            result(false)
            return nil
        }
        DNSServiceSetDispatchQueue(service, Self.queue)
    }

    private static let queue = DispatchQueue(label: "mac announcer")

    deinit {
        // On the same queue as the callback, so it can never run after the listener is gone.
        guard let service else { return }
        let ending = Ending(service: service, listener: listener)
        Self.queue.async {
            DNSServiceRefDeallocate(ending.service)
            ending.listener.release()
        }
    }
}
