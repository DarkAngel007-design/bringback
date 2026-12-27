import Foundation
import SQLite3
import Testing
@testable import Core

@Suite struct HistoryStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString)")
    private var file: URL { folder.appending(path: "deep/history.sqlite") }

    @Test func itIsStillThereAfterARestart() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let strange = "Grüße 🪃'; SELECT 1; --.jpg"
        let first = try HistoryStore(file: file)
        let old = try first.add(.sent, .text, "Milk", date: Date(timeIntervalSince1970: 10))
        let new = try first.add(
            .received, .photo, strange, url: URL(filePath: "/tmp/\(strange)"), date: Date(timeIntervalSince1970: 20)
        )
        let store = try HistoryStore(file: file)
        #expect(try store.latest() == [new, old])
        #expect(try store.latest(1) == [new])
        // Only this person can read it.
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)

        try store.remove([new.id])
        #expect(try store.latest() == [old])
        try store.removeAll()
        #expect(try store.latest().isEmpty)
        #expect(try Data(contentsOf: file).range(of: Data("Milk".utf8)) == nil)
    }

    @Test func aHistoryFromANewerAppIsLeftAlone() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try HistoryStore(file: file)
        var database: OpaquePointer?
        sqlite3_open(file.path, &database)
        sqlite3_exec(database, "PRAGMA user_version = 99", nil, nil, nil)
        sqlite3_close(database)
        #expect(throws: HistoryStore.Failure.self) { try HistoryStore(file: file) }
    }
}
