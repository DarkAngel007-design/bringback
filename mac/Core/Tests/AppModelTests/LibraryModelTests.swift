import Foundation
import Testing
@testable import AppModel
@testable import Core

@MainActor @Suite struct LibraryModelTests {
    private let defaults = UserDefaults(suiteName: "library-\(UUID().uuidString)") ?? .standard

    private func filled() throws -> LibraryModel {
        let model = LibraryModel(file: nil, defaults: defaults)
        model.add(URL(filePath: "/tmp/board.jpg"), .received)
        model.add(URL(filePath: "/tmp/notes.pdf"), .sent)
        model.add(try #require(SentText("https://example.com/a")), .received)
        model.add(try #require(SentText("Room 1204, second floor")), .sent)
        return model
    }

    @Test func everythingHasItsPlace() throws {
        let model = try filled()
        #expect(model.shown.map(\.text) == ["https://example.com/a", "notes.pdf", "board.jpg"])
        #expect(model.entries.first?.kind == .text)
        model.place = .photos
        #expect(model.shown.map(\.text) == ["board.jpg"])
        model.place = .links
        #expect(model.shown.map(\.kind) == [.link])
        model.place = .recents
        model.search = "NOTES"
        #expect(model.shown.map(\.text) == ["notes.pdf"])
    }

    @Test func codesAreNotKept() throws {
        let model = LibraryModel(file: nil, defaults: defaults)
        model.add(try #require(SentText("482913")), .received)
        #expect(model.entries.isEmpty)
    }

    @Test func theNewestStaysPickedAndRemovingGoesOn() throws {
        let model = try filled()
        #expect(model.pickedEntry?.text == "https://example.com/a")
        model.move(1)
        #expect(model.pickedEntry?.text == "notes.pdf")
        // The person looks at something older, so a new file does not take it away.
        model.add(URL(filePath: "/tmp/new.jpg"), .received)
        #expect(model.pickedEntry?.text == "notes.pdf")
        model.remove(try #require(model.picked))
        #expect(model.pickedEntry?.text == "board.jpg")
        model.move(5)
        #expect(model.pickedEntry?.text == "board.jpg")
        model.clear()
        #expect(model.entries.isEmpty && model.picked == nil)
    }

    @Test func theLayoutIsRemembered() {
        let model = LibraryModel(file: nil, defaults: defaults)
        #expect(model.layout == .columns)
        model.layout = .gallery
        #expect(LibraryModel(file: nil, defaults: defaults).layout == .gallery)
    }

    @Test func daysBeginAtMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27)))
        func entry(_ id: Int64, _ date: Date) -> HistoryEntry {
            HistoryEntry(id: id, way: .sent, kind: .file, text: "\(id)", url: nil, date: date)
        }
        let days = LibraryModel.days(
            of: [entry(3, midnight + 5), entry(2, midnight), entry(1, midnight - 1)], in: calendar
        )
        #expect(days.map { $0.entries.map(\.id) } == [[3, 2], [1]])
    }
}
