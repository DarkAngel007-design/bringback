import Core
import Foundation
import Observation
import os

/// The clipboard of this Mac. A test can stand in for it.
@MainActor
public protocol Clipboard {
    /// Goes up with every change, whoever makes it.
    var changes: Int { get }
    func read() -> String?
    /// Clipboard managers do not keep what is secret.
    func write(_ text: String, isSecret: Bool)
    func clear()
}

/// Text and links that go from one clipboard to the other.
@MainActor @Observable
public final class ClipModel {
    public enum Headline: Equatable, Sendable {
        /// The first line of what the phone sent.
        case copied(String)
        case code
        case opened(host: String)
        case sending
        case sent
        case failed(Notice)
    }

    public private(set) var headline: Headline?
    /// Called for text and links that have reached the other side.
    public var onText: (@MainActor (SentText, HistoryEntry.Way) -> Void)?

    private let clipboard: any Clipboard
    private let open: @MainActor (URL) -> Void
    private let live: LivePhone
    private let pair: @MainActor () -> (mac: DeviceIdentity, phone: PairedPhone)?
    private let linger: Duration
    private let codeLasts: Duration
    private let logger = Logger(subsystem: AppInfo.name, category: "clipboard")
    private var hiding: Task<Void, Never>?
    private var clearing: Task<Void, Never>?

    /// `linger` and `codeLasts` are there for tests.
    public init(
        clipboard: any Clipboard,
        live: LivePhone,
        pair: @escaping @MainActor () -> (mac: DeviceIdentity, phone: PairedPhone)?,
        linger: Duration = .seconds(4),
        codeLasts: Duration = .seconds(60),
        open: @escaping @MainActor (URL) -> Void
    ) {
        self.clipboard = clipboard
        self.live = live
        self.pair = pair
        self.linger = linger
        self.codeLasts = codeLasts
        self.open = open
    }

    /// The phone has sent this.
    public func take(_ sent: SentText) {
        clipboard.write(sent.text, isSecret: sent.isCode)
        clearing?.cancel()
        onText?(sent, .received)
        if sent.opens, let link = sent.link, !sent.isNearby {
            open(link)
            show(.opened(host: link.host() ?? ""))
        } else if sent.isCode {
            clearLater()
            show(.code)
        } else {
            let line = sent.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            show(.copied(String(line.prefix(80))))
        }
    }

    /// The person wants what is in the clipboard to be on the phone.
    public func send() async {
        await send(clipboard.read() ?? "")
    }

    /// Puts text into the phone's clipboard. A link can be opened there. Returns false if it did not arrive.
    @discardableResult
    public func send(_ text: String) async -> Bool {
        guard let sent = SentText(text, opens: true) else {
            show(.failed(text.isEmpty ? .nothingCopied : .tooLong))
            return false
        }
        return await send(sent)
    }

    private func send(_ sent: SentText) async -> Bool {
        guard let pair = pair(), let place = live.address else {
            show(.failed(.phoneAway))
            return false
        }
        show(.sending)
        do {
            try await LinkClient(identity: pair.mac).send(sent, to: place, expecting: pair.phone.fingerprint)
            show(.sent)
            onText?(sent, .sent)
            return true
        } catch {
            logger.error("Could not send the clipboard: \(type(of: error))")
            show(.failed(.phoneAway))
            return false
        }
    }

    /// Opens an entry in the phone's calendar, for the person to check and save. Returns what went wrong.
    public func send(entry: SentText) async -> Notice? {
        guard let pair = pair(), let place = live.address else { return .phoneAway }
        do {
            try await LinkClient(identity: pair.mac).send(entry, to: place, expecting: pair.phone.fingerprint)
            return nil
        } catch LinkError.refused {
            // It knows texts, but not entries.
            return .phoneIsOlder
        } catch {
            logger.error("Could not send an entry: \(type(of: error))")
            return .phoneAway
        }
    }

    public func dismiss() {
        hiding?.cancel()
        headline = nil
    }

    private func show(_ new: Headline) {
        headline = new
        hiding?.cancel()
        if new == .sending { return }
        hiding = Task {
            try? await Task.sleep(for: linger)
            if !Task.isCancelled { headline = nil }
        }
    }

    /// Unless the person has copied something else by then.
    private func clearLater() {
        let mine = clipboard.changes
        clearing = Task {
            try? await Task.sleep(for: codeLasts)
            if !Task.isCancelled, clipboard.changes == mine { clipboard.clear() }
        }
    }
}

extension Notice {
    static let nothingCopied = Notice(
        title: "Nothing to send yet", nextStep: "Copy some text or a link first, then send it."
    )
    static let tooLong = Notice(
        title: "That's a lot of text", nextStep: "Save it as a file, and drop the file on the notch."
    )
    static let phoneIsOlder = Notice(
        title: "Your phone has an older \(AppInfo.name)",
        nextStep: "It can't take calendar entries yet. Update it on your phone, then ask again."
    )
    static let phoneAway = Notice(
        title: "Your phone isn't there right now",
        nextStep: "Check that it's on the same Wi-Fi. Then send it again."
    )
}
