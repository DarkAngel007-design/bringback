import Core
import Foundation
import Observation
import os
import UniformTypeIdentifiers

/// What the app's window shows: everything that was shared, and how the person wants to see it.
@MainActor @Observable
public final class LibraryModel {
    public enum Layout: String, CaseIterable, Identifiable, Sendable {
        case columns, filmstrip, gallery, list, sideBySide
        public var id: Self { self }
    }

    public enum Place: Hashable, Sendable {
        case recents, photos, files, links, phone
    }

    public struct Day: Identifiable, Equatable, Sendable {
        public let id: Date
        public let entries: [HistoryEntry]
    }

    /// The newest comes first.
    public private(set) var entries: [HistoryEntry] = []
    public var place: Place? = .recents
    public var search = ""
    public var picked: HistoryEntry.ID?
    /// The file that Quick Look shows large.
    public var looking: URL?
    /// Kept for the next time.
    public var layout: Layout { didSet { defaults.set(layout.rawValue, forKey: Self.key) } }

    private static let key = "windowLayout"
    private let store: HistoryStore?
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: AppInfo.name, category: "history")

    /// Where the history is kept.
    public static var file: URL {
        URL.applicationSupportDirectory.appending(path: "\(AppInfo.name)/history.sqlite")
    }

    /// Without a `file`, or if it cannot be opened, the app works but forgets when it closes.
    public init(file: URL?, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = defaults.string(forKey: Self.key).flatMap(Layout.init) ?? .columns
        do {
            store = try HistoryStore(file: file)
        } catch {
            logger.error("The history cannot be opened: \(error)")
            store = try? HistoryStore()
        }
        reload()
        picked = shown.first?.id
    }

    public var shown: [HistoryEntry] {
        entries.filter { entry in
            let isHere = switch place {
            case .photos: entry.kind == .photo
            case .files: entry.kind == .file
            case .links: entry.kind == .link
            // Text is part of the conversation, and not a file to look for.
            case .recents, .phone, nil: entry.kind != .text
            }
            return isHere && (search.isEmpty || entry.text.localizedCaseInsensitiveContains(search))
        }
    }

    public var days: [Day] { Self.days(of: shown, in: .current) }

    public var pickedEntry: HistoryEntry? { shown.first { $0.id == picked } }

    /// What the arrow keys go through in Quick Look.
    public var files: [URL] { shown.compactMap(\.url).filter { FileManager.default.fileExists(atPath: $0.path) } }

    public func add(_ url: URL, _ way: HistoryEntry.Way) {
        let isPhoto = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
        save(way, isPhoto ? .photo : .file, url.lastPathComponent, url)
    }

    /// Codes to sign in with are never kept.
    public func add(_ sent: SentText, _ way: HistoryEntry.Way) {
        guard !sent.isCode else { return }
        save(way, sent.link == nil ? .text : .link, sent.text, nil)
    }

    private func save(_ way: HistoryEntry.Way, _ kind: HistoryEntry.Kind, _ text: String, _ url: URL?) {
        // Whoever looks at the newest wants to see the next one too.
        let wasAtTop = picked == nil || picked == shown.first?.id
        do {
            guard let entry = try store?.add(way, kind, text, url: url) else { return }
            entries.insert(entry, at: 0)
        } catch {
            logger.error("Could not save to the history: \(error)")
        }
        if wasAtTop { picked = shown.first?.id }
    }

    /// Forgets one entry. The file stays where it is.
    public func remove(_ id: HistoryEntry.ID) {
        let now = shown
        let index = now.firstIndex { $0.id == id }
        change { try $0.remove([id]) }
        guard picked == id, let index else { return }
        let left = shown
        picked = left.isEmpty ? nil : left[min(index, left.count - 1)].id
    }

    public func clear() {
        change { try $0.removeAll() }
        picked = nil
    }

    private func change(_ work: (HistoryStore) throws -> Void) {
        do {
            if let store { try work(store) }
        } catch {
            logger.error("Could not change the history: \(error)")
        }
        reload()
    }

    private func reload() {
        do {
            entries = try store?.latest() ?? []
        } catch {
            logger.error("Could not read the history: \(error)")
        }
    }

    /// Goes to an entry that is so many steps away, for the arrow keys.
    public func move(_ steps: Int) {
        let now = shown
        guard !now.isEmpty else { return }
        let index = now.firstIndex { $0.id == picked } ?? 0
        picked = now[min(max(index + steps, 0), now.count - 1)].id
    }

    /// Opens or closes Quick Look, as the space bar does in the Finder.
    public func look() {
        if looking != nil {
            looking = nil
        } else if let url = pickedEntry?.url, FileManager.default.fileExists(atPath: url.path) {
            looking = url
        }
    }

    /// Quick Look went on to another file.
    public func lookedAt(_ url: URL?) {
        guard let url, pickedEntry?.url != url else { return }
        if let entry = shown.first(where: { $0.url == url }) { picked = entry.id }
    }

    static func days(of entries: [HistoryEntry], in calendar: Calendar) -> [Day] {
        var days: [Day] = []
        for entry in entries {
            let start = calendar.startOfDay(for: entry.date)
            if days.last?.id == start, let last = days.popLast() {
                days.append(Day(id: start, entries: last.entries + [entry]))
            } else {
                days.append(Day(id: start, entries: [entry]))
            }
        }
        return days
    }
}
