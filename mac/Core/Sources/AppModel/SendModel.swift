import Core
import Foundation
import Observation
import os

/// The files on their way to the phone. The notch and the menu bar panel both show this.
///
/// Files are sent one at a time. If the phone is out of reach they wait, and go when it is back.
@MainActor @Observable
public final class SendModel {
    public enum Status: Equatable, Sendable {
        case waiting
        /// Reading the file once, so the phone can check it later.
        case preparing
        /// From 0 to 1.
        case sending(Double)
        case sent
        case failed(Notice)
    }

    public struct Item: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let url: URL
        public var name: String { url.lastPathComponent }
        public fileprivate(set) var status = Status.waiting
    }

    /// The one thing that matters most right now.
    public enum Headline: Equatable, Sendable {
        case drop(phone: String)
        case notPaired
        /// Say why, before macOS asks for access to the local network.
        case explainNetwork
        case networkBlocked
        case failed(name: String, Notice)
        case sending(name: String, progress: Double?, more: Int)
        case waiting(phone: String, count: Int)
        case sent(name: String)

        /// True when the person has to do something, so nothing else should hide it.
        public var needsPerson: Bool {
            switch self {
            case .drop, .notPaired, .explainNetwork, .networkBlocked, .failed: true
            case .sending, .waiting, .sent: false
            }
        }
    }

    public private(set) var items: [Item] = []
    /// True while the person is dragging a file somewhere on the screen.
    public var isDragging = false
    /// Called once for each file that is on the phone now.
    public var onSent: (@MainActor (URL) -> Void)?

    private var showsNotPaired = false

    private let pair: @MainActor () -> (mac: DeviceIdentity, phone: PairedPhone)?
    private let finder: any PhoneFinder
    private let network: NetworkAccess
    private let pause: Duration
    private let linger: Duration
    private let logger = Logger(subsystem: AppInfo.name, category: "sending")
    private var prepared: [UUID: PreparedFile] = [:]
    /// Who offered a file to the phone. It may have part of these.
    private var offered: [UUID: FileSender] = [:]
    private var current: (id: UUID, task: Task<Void, any Error>)?
    private var working: Task<Void, Never>?

    /// `pause` is the wait before looking for the phone again, and `linger` is how long a finished
    /// file stays visible.
    public init(
        pair: @escaping @MainActor () -> (mac: DeviceIdentity, phone: PairedPhone)?,
        network: NetworkAccess,
        finder: any PhoneFinder = BonjourFinder(),
        pause: Duration = .seconds(5),
        linger: Duration = .seconds(3)
    ) {
        self.pair = pair
        self.finder = finder
        self.network = network
        self.pause = pause
        self.linger = linger
    }

    public var headline: Headline? {
        let phone = pair()?.phone.name
        if isDragging { return phone.map(Headline.drop) ?? .notPaired }
        if showsNotPaired { return .notPaired }
        if network.isAsking { return .explainNetwork }
        if network.isBlocked, next != nil { return .networkBlocked }
        for item in items {
            if case .failed(let notice) = item.status { return .failed(name: item.name, notice) }
        }
        let waiting = items.count { $0.status == .waiting }
        for item in items {
            switch item.status {
            case .preparing: return .sending(name: item.name, progress: nil, more: waiting)
            case .sending(let progress): return .sending(name: item.name, progress: progress, more: waiting)
            default: continue
            }
        }
        if waiting > 0, let phone { return .waiting(phone: phone, count: waiting) }
        return items.last { $0.status == .sent }.map { .sent(name: $0.name) }
    }

    /// Adds files to send. They go in this order.
    public func add(_ urls: [URL]) {
        guard pair() != nil else {
            showsNotPaired = true
            Task {
                try? await Task.sleep(for: linger)
                showsNotPaired = false
            }
            return
        }
        items += urls.map { Item(id: UUID(), url: $0) }
        work()
    }

    /// Stops sending a file, or clears one that failed. The phone throws away what it has of it.
    public func remove(_ id: UUID) {
        let sending = current?.id == id ? current?.task : nil
        sending?.cancel()
        items.removeAll { $0.id == id }
        guard let half = prepared.removeValue(forKey: id), let sender = offered.removeValue(forKey: id) else { return }
        Task {
            // Not before the bytes have stopped, or they could come after it.
            _ = await sending?.result
            await sender.forget(half)
        }
    }

    /// Stops the file that is on its way right now. The ones after it still go.
    public func removeCurrent() {
        if let current { remove(current.id) }
    }

    public func clearFailed() {
        for item in items {
            if case .failed = item.status { remove(item.id) }
        }
    }

    /// Call when a phone was paired, replaced or removed.
    public func phoneChanged() {
        let earlier = working
        earlier?.cancel()
        current?.task.cancel()
        Task {
            // Let it finish first, so an interrupted file is back in the queue before we look again.
            await earlier?.value
            working = nil
            work()
        }
    }

    private var next: Item? { items.first { $0.status == .waiting } }

    private func work() {
        guard working == nil, next != nil, pair() != nil else { return }
        network.whenExplained { [weak self] in self?.startWorking() }
    }

    private func startWorking() {
        guard working == nil, next != nil else { return }
        working = Task {
            while next != nil, let (mac, phone) = pair(), !Task.isCancelled {
                await sendWhenFound(mac: mac, phone: phone)
                // Out of reach. Look again from the start, because its address may have changed.
                if next != nil { try? await Task.sleep(for: pause) }
            }
            if !Task.isCancelled { working = nil }
        }
    }

    /// Looks for the phone only while something is waiting, then sends everything that is.
    private func sendWhenFound(mac: DeviceIdentity, phone: PairedPhone) async {
        for await sighting in finder.look(for: phone.fingerprint) {
            network.isBlocked = sighting == .notAllowed
            // Everything may have been removed while we were looking.
            guard next != nil else { return }
            guard case .found(let address) = sighting else { continue }
            let sender = FileSender(
                identity: mac, host: address.host, port: address.port, expecting: phone.fingerprint
            )
            while let item = next, !Task.isCancelled {
                guard await send(item.id, item.url, with: sender) else { return }
            }
            return
        }
    }

    /// Returns false if the phone could not be reached.
    private func send(_ id: UUID, _ url: URL, with sender: FileSender) async -> Bool {
        let task = Task {
            set(id, .preparing)
            let file: PreparedFile = if let ready = prepared[id] { ready } else { try await PreparedFile(url) }
            try Task.checkCancellation()
            prepared[id] = file
            offered[id] = sender
            set(id, .sending(0))
            let steps = ProgressSteps()
            try await sender.send(file) { progress in
                guard let step = steps.next(progress) else { return }
                Task { @MainActor in self.advance(id, to: step) }
            }
        }
        current = (id, task)
        defer { current = nil }
        do {
            try await task.value
            set(id, .sent)
            onSent?(url)
            (prepared[id], offered[id]) = (nil, nil)
            Task {
                try? await Task.sleep(for: linger)
                items.removeAll { $0.id == id }
            }
            return true
        } catch TransferError.unreachable {
            set(id, .waiting)
            return false
        } catch {
            if task.isCancelled {
                // Removed by the person, or the phone changed and this file goes to the new one.
                set(id, .waiting)
                return true
            }
            logger.error("Could not send a file: \(error)")
            (prepared[id], offered[id]) = (nil, nil)
            set(id, .failed(Notice(error)))
            return true
        }
    }

    private func set(_ id: UUID, _ status: Status) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].status = status
    }

    /// Steps can arrive out of order, so this only ever moves forward.
    private func advance(_ id: UUID, to step: Double) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              case .sending(let shown) = items[index].status, step > shown
        else { return }
        items[index].status = .sending(step)
    }
}

/// Lets through one update per percent. A fast transfer would otherwise report thousands a second.
private final class ProgressSteps: @unchecked Sendable {
    private let lock = NSLock()
    private var percent = -1

    func next(_ progress: FileSender.Progress) -> Double? {
        let reached = progress.total == 0 ? 100 : Int(Double(progress.sent) / Double(progress.total) * 100)
        return lock.withLock {
            guard reached > percent else { return nil }
            percent = reached
            return Double(reached) / 100
        }
    }
}

extension Notice {
    init(_ error: any Error) {
        switch error {
        case TransferError.isFolder:
            self.init(title: "Folders can't be sent yet", nextStep: "Send the files inside it instead.")
        case TransferError.unreadable:
            self.init(title: "The file can't be opened", nextStep: "Check that it still exists, then drop it again.")
        case TransferError.fileChanged:
            self.init(title: "The file changed while it was sent", nextStep: "Save your changes, then drop it again.")
        case TransferError.refused(let message, let nextStep):
            self.init(title: message, nextStep: nextStep)
        default:
            self.init(title: "The file couldn't be sent", nextStep: "Drop it again to retry.")
        }
    }
}
