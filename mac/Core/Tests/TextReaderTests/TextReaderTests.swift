import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import TextReader

@Suite(.serialized, .timeLimit(.minutes(2))) final class TextReaderTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Photos \(UUID())")

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func read(
        _ image: CGImage, as type: UTType = .png, orientation: Int = 1
    ) throws -> String {
        let file = folder.appending(path: "photo.\(type.preferredFilenameExtension ?? "png")")
        try Drawing.save(image, to: file, as: type, orientation: orientation)
        return try TextReader.read(file).text
    }

    private let page: [Drawing.Words] = [
        .init(text: "Project meeting", left: 100, top: 100),
        .init(text: "Send the budget by Friday", left: 100, top: 180),
        .init(text: "Book a room for 12 people", left: 100, top: 260)
    ]
    private let pageText = "Project meeting\nSend the budget by Friday\nBook a room for 12 people"

    @Test(arguments: [UTType.png, .jpeg, .heic, .tiff])
    func readsAPage(type: UTType) throws {
        #expect(try read(Drawing().image(page), as: type) == pageText)
    }

    @Test func readsAPhotoThatIsStoredSideways() throws {
        // 6 means: turn a quarter to the right to see it the right way up.
        let stored = try Drawing.sideways(Drawing().image(page))
        #expect(try read(stored, as: .jpeg, orientation: 6) == pageText)
    }

    @Test func readsAHandwritingStyleOnATiltedDimPhoto() throws {
        var drawing = Drawing()
        drawing.font = "Bradley Hand"
        drawing.paper = CGColor(gray: 0.55, alpha: 1)
        drawing.ink = CGColor(red: 0.1, green: 0.1, blue: 0.4, alpha: 1)
        drawing.tilt = 4
        // A capital may be read as a small letter, which does not change the meaning.
        #expect(try read(drawing.image(page), as: .jpeg).lowercased() == pageText.lowercased())
    }

    @Test func readsOneColumnBeforeTheNext() throws {
        let text = try read(Drawing().image([
            .init(text: "This week", left: 100, top: 100),
            .init(text: "Call the printer", left: 100, top: 180),
            .init(text: "Order new chairs", left: 100, top: 260),
            .init(text: "Next week", left: 900, top: 100),
            .init(text: "Test the demo", left: 900, top: 180),
            .init(text: "Write the report", left: 900, top: 260)
        ]))
        #expect(text == """
        This week
        Call the printer
        Order new chairs

        Next week
        Test the demo
        Write the report
        """)
    }

    @Test func keepsEachPriceBesideItsItemOnAReceipt() throws {
        var drawing = Drawing()
        drawing.size = CGSize(width: 900, height: 1200)
        let text = try read(drawing.image([
            .init(text: "Corner Cafe", left: 280, top: 80),
            .init(text: "24/12/2026", left: 300, top: 150),
            .init(text: "Coffee", left: 60, top: 300), .init(text: "3.50", left: 720, top: 300),
            .init(text: "Carrot cake", left: 60, top: 370), .init(text: "4.25", left: 720, top: 370),
            .init(text: "Total", left: 60, top: 440), .init(text: "7.75", left: 720, top: 440)
        ]))
        #expect(text == "Corner Cafe\n24/12/2026\n\nCoffee\t3.50\nCarrot cake\t4.25\nTotal\t7.75")
    }

    @Test(arguments: [-6, 6])
    func keepsPricesBesideTheirItemsOnATiltedReceipt(tilt: Int) throws {
        var drawing = Drawing()
        drawing.size = CGSize(width: 1100, height: 1000)
        drawing.tilt = CGFloat(tilt)
        let text = try read(drawing.image([
            .init(text: "Coffee", left: 150, top: 350), .init(text: "3.50", left: 850, top: 350),
            .init(text: "Carrot cake", left: 150, top: 420), .init(text: "4.25", left: 850, top: 420),
            .init(text: "Total", left: 150, top: 490), .init(text: "7.75", left: 850, top: 490)
        ]))
        #expect(text == "Coffee\t3.50\nCarrot cake\t4.25\nTotal\t7.75")
    }

    @Test func emptyWallHasNoText() throws {
        #expect(try read(Drawing().image([])) == "")
    }

    @Test func otherFilesAreNotPhotos() throws {
        let file = folder.appending(path: "notes.jpg")
        try Data("not a photo".utf8).write(to: file)
        #expect(throws: TextReaderError.notAnImage) { try TextReader.read(file) }
        #expect(throws: TextReaderError.notAnImage) { try TextReader.read(folder.appending(path: "missing.jpg")) }
    }

    @Test func enormousPhotosAreMadeSmallerFirst() throws {
        var drawing = Drawing()
        drawing.size = CGSize(width: 9000, height: 3000)
        let file = folder.appending(path: "wide.jpg")
        try Drawing.save(drawing.image([]), to: file, as: .jpeg)
        let image = try TextReader.upright(file)
        #expect(image.width == 6000 && image.height == 2000)
    }
}

@Suite struct ReadingOrderTests {
    private func line(_ text: String, _ left: Double, _ top: Double, _ width: Double = 0.3) -> TextLine {
        TextLine(text: text, confidence: 1, box: CGRect(x: left, y: top, width: width, height: 0.04))
    }

    private func order(_ lines: [TextLine], aspect: CGFloat = 1) -> [[[String]]] {
        ReadingOrder.blocks(lines.shuffled(), aspect: aspect).map { $0.map { $0.map(\.text) } }
    }

    @Test func titleAboveTwoColumnsComesFirst() {
        #expect(order([
            line("Title", 0.1, 0.05, 0.8),
            line("Milk", 0.1, 0.2), line("Bread", 0.1, 0.25), line("Paint", 0.6, 0.2), line("Nails", 0.6, 0.25)
        ]) == [[["Title"]], [["Milk"], ["Bread"]], [["Paint"], ["Nails"]]])
    }

    @Test func theShapeOfThePhotoDecidesWhatCountsAsAColumn() {
        // The same boxes: a wide gap on a wide photo, and a narrow one on a tall photo.
        let lines = [
            line("Milk", 0.1, 0.1), line("Bread", 0.1, 0.15), line("Paint", 0.45, 0.1), line("Nails", 0.45, 0.15)
        ]
        #expect(order(lines, aspect: 3).count == 2)
        #expect(order(lines, aspect: 0.5) == [[["Milk", "Paint"], ["Bread", "Nails"]]])
    }

    @Test func paragraphsBecomeBlocks() {
        #expect(order([line("A1", 0.1, 0.1), line("A2", 0.1, 0.15), line("B1", 0.1, 0.4), line("B2", 0.1, 0.45)])
            == [[["A1"], ["A2"]], [["B1"], ["B2"]]])
    }

    @Test func wordsOnOneRowReadLeftToRight() {
        #expect(order([line("Total", 0.1, 0.1, 0.1), line("12.50", 0.22, 0.105, 0.1), line("Thanks", 0.1, 0.15, 0.1)])
            == [[["Total", "12.50"], ["Thanks"]]])
    }

    @Test func nothingGivesNothing() {
        #expect(order([]) == [])
    }

    @Test func linesSurviveBeingWrittenAndRead() throws {
        let line = line("Hello", 0.1, 0.2)
        #expect(try JSONDecoder().decode(TextLine.self, from: JSONEncoder().encode(line)) == line)
    }
}
