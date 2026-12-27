import Foundation
import SQLite3

/// Something that went to the phone or came from it.
public struct HistoryEntry: Identifiable, Equatable, Hashable, Sendable {
    public enum Way: String, Sendable { case sent, received }
    public enum Kind: String, Sendable { case photo, file, link, text }

    public let id: Int64
    public let way: Way
    public let kind: Kind
    /// The name of a file, or else the link or the text itself.
    public let text: String
    /// Where the file is on this Mac, or was when it was saved.
    public let url: URL?
    public let date: Date

    public init(id: Int64, way: Way, kind: Kind, text: String, url: URL?, date: Date) {
        self.id = id
        self.way = way
        self.kind = kind
        self.text = text
        self.url = url
        self.date = date
    }
}

/// Remembers what went back and forth, in a small database that only this person can read.
public final class HistoryStore: @unchecked Sendable {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    /// One step for each version. Never change one that was released. Add another instead.
    private static let migrations = [
        """
        CREATE TABLE entry (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            way TEXT NOT NULL, kind TEXT NOT NULL, text TEXT NOT NULL, path TEXT, at REAL NOT NULL
        );
        CREATE INDEX entry_at ON entry (at DESC);
        """
    ]

    private let lock = NSLock()
    private let database: OpaquePointer

    /// Without a `file`, everything is forgotten when the app closes.
    public init(file: URL? = nil) throws {
        if let file {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(file?.path ?? ":memory:", &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            sqlite3_close(opened)
            throw Failure(description: "The history cannot be opened (\(result))")
        }
        database = opened
        try migrate()
        if let file {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }

    deinit { sqlite3_close(database) }

    /// The newest comes first.
    public func latest(_ count: Int = 1_000) throws -> [HistoryEntry] {
        try lock.withLock {
            var found: [HistoryEntry] = []
            let ask = "SELECT id, way, kind, text, path, at FROM entry ORDER BY at DESC, id DESC LIMIT ?"
            try run(ask, [.whole(Int64(count))]) { row in
                func text(_ column: Int32) -> String? { sqlite3_column_text(row, column).map { String(cString: $0) } }
                guard let way = text(1).flatMap(HistoryEntry.Way.init),
                      let kind = text(2).flatMap(HistoryEntry.Kind.init)
                else { return }
                found.append(HistoryEntry(
                    id: sqlite3_column_int64(row, 0), way: way, kind: kind, text: text(3) ?? "",
                    url: text(4).map { URL(filePath: $0) },
                    date: Date(timeIntervalSince1970: sqlite3_column_double(row, 5))
                ))
            }
            return found
        }
    }

    public func add(
        _ way: HistoryEntry.Way, _ kind: HistoryEntry.Kind, _ text: String, url: URL? = nil, date: Date = Date()
    ) throws -> HistoryEntry {
        try lock.withLock {
            let path = url.map { Value.text($0.path) } ?? .nothing
            try run(
                "INSERT INTO entry (way, kind, text, path, at) VALUES (?, ?, ?, ?, ?)",
                [.text(way.rawValue), .text(kind.rawValue), .text(text), path, .real(date.timeIntervalSince1970)]
            )
            let id = sqlite3_last_insert_rowid(database)
            return HistoryEntry(id: id, way: way, kind: kind, text: text, url: url, date: date)
        }
    }

    /// Forgets these, and leaves the files where they are.
    public func remove(_ ids: Set<Int64>) throws {
        try lock.withLock {
            for id in ids { try run("DELETE FROM entry WHERE id = ?", [.whole(id)]) }
        }
    }

    public func removeAll() throws {
        try lock.withLock {
            try run("DELETE FROM entry")
            // Otherwise deleted text stays readable in the file.
            try run("VACUUM")
        }
    }

    private func migrate() throws {
        try run("PRAGMA secure_delete = ON")
        var version = 0
        try run("PRAGMA user_version") { version = Int(sqlite3_column_int64($0, 0)) }
        guard version <= Self.migrations.count else {
            throw Failure(description: "The history was written by a newer version of the app")
        }
        for (index, step) in Self.migrations.enumerated().dropFirst(version) {
            let whole = "BEGIN; \(step) PRAGMA user_version = \(index + 1); COMMIT;"
            guard sqlite3_exec(database, whole, nil, nil, nil) == SQLITE_OK else { throw problem() }
        }
    }

    private enum Value {
        case whole(Int64), real(Double), text(String), nothing
    }

    private func run(_ command: String, _ values: [Value] = [], row: (OpaquePointer) -> Void = { _ in }) throws {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(database, command, -1, &prepared, nil) == SQLITE_OK, let prepared else {
            throw problem()
        }
        defer { sqlite3_finalize(prepared) }
        // Tells SQLite to make its own copy of the text.
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            let result = switch value {
            case .whole(let number): sqlite3_bind_int64(prepared, place, number)
            case .real(let number): sqlite3_bind_double(prepared, place, number)
            case .text(let text): sqlite3_bind_text(prepared, place, text, -1, copied)
            case .nothing: sqlite3_bind_null(prepared, place)
            }
            guard result == SQLITE_OK else { throw problem() }
        }
        while true {
            switch sqlite3_step(prepared) {
            case SQLITE_ROW: row(prepared)
            case SQLITE_DONE: return
            default: throw problem()
            }
        }
    }

    private func problem() -> Failure { Failure(description: String(cString: sqlite3_errmsg(database))) }
}
