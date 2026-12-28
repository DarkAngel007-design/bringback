import Foundation
import NIOCore

/// Who is connected right now, and who is still on the way in.
///
/// Anybody on the Wi-Fi can open a connection, and macOS gives an app only 256 open files. So only a few may be
/// on their way in at once. If there are more, the oldest from whoever has the most has to go, which leaves
/// room for a phone that comes in between.
final class OpenConnections: @unchecked Sendable {
    private struct Entry {
        let channel: any Channel
        let from: String
        var isComing = true
    }

    private let most: Int
    private let lock = NSLock()
    private var entries: [ObjectIdentifier: Entry] = [:]
    /// In the order in which they came.
    private var coming: [ObjectIdentifier] = []

    init(mostComing: Int) { most = mostComing }

    func add(_ channel: any Channel) {
        let id = ObjectIdentifier(channel)
        let surplus = lock.withLock { () -> (any Channel)? in
            entries[id] = Entry(channel: channel, from: channel.remoteAddress?.ipAddress ?? "")
            coming.append(id)
            guard coming.count > most else { return nil }
            let crowds = Dictionary(grouping: coming) { entries[$0]?.from ?? "" }
            guard let oldest = crowds.values.max(by: { $0.count < $1.count })?.first else { return nil }
            coming.removeAll { $0 == oldest }
            return entries[oldest]?.channel
        }
        channel.closeFuture.whenComplete { [self] _ in
            lock.withLock {
                entries[id] = nil
                coming.removeAll { $0 == id }
            }
        }
        surplus?.close(promise: nil)
    }

    /// It has shown a key that we trust, and asked for something.
    func isIn(_ channel: any Channel) {
        let id = ObjectIdentifier(channel)
        lock.withLock { coming.removeAll { $0 == id } }
    }

    func closeAll() {
        for entry in lock.withLock({ Array(entries.values) }) { entry.channel.close(promise: nil) }
    }
}
