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
    ) async throws -> String {
        let file = folder.appending(path: "photo.\(type.preferredFilenameExtension ?? "png")")
        try Drawing.save(image, to: file, as: type, orientation: orientation)
        return try await Photos.alone { try TextReader.read(file).text }
    }

    private let page: [Drawing.Words] = [
        .init(text: "Project meeting", left: 100, top: 100),
        .init(text: "Send the budget by Friday", left: 100, top: 180),
        .init(text: "Book a room for 12 people", left: 100, top: 260)
    ]
    private let pageText = "Project meeting\nSend the budget by Friday\nBook a room for 12 people"

    @Test(arguments: [UTType.png, .jpeg, .heic, .tiff])
    func readsAPage(type: UTType) async throws {
        #expect(try await read(Drawing().image(page), as: type) == pageText)
    }

    @Test func readsAPhotoThatIsStoredSideways() async throws {
        // 6 means: turn a quarter to the right to see it the right way up.
        let stored = try Drawing.sideways(Drawing().image(page))
        #expect(try await read(stored, as: .jpeg, orientation: 6) == pageText)
    }

    @Test func readsAHandwritingStyleOnATiltedDimPhoto() async throws {
        var drawing = Drawing()
        drawing.font = "Bradley Hand"
        drawing.paper = CGColor(gray: 0.55, alpha: 1)
        drawing.ink = CGColor(red: 0.1, green: 0.1, blue: 0.4, alpha: 1)
        drawing.tilt = 4
        // A capital may be read as a small letter, which does not change the meaning.
        #expect(try await read(drawing.image(page), as: .jpeg).lowercased() == pageText.lowercased())
    }

    @Test func readsOneColumnBeforeTheNext() async throws {
        let text = try await read(Drawing().image([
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

    @Test func keepsEachPriceBesideItsItemOnAReceipt() async throws {
        var drawing = Drawing()
        drawing.size = CGSize(width: 900, height: 1200)
        let text = try await read(drawing.image([
            .init(text: "Corner Cafe", left: 280, top: 80),
            .init(text: "24/12/2026", left: 300, top: 150),
            .init(text: "Coffee", left: 60, top: 300), .init(text: "3.50", left: 720, top: 300),
            .init(text: "Carrot cake", left: 60, top: 370), .init(text: "4.25", left: 720, top: 370),
            .init(text: "Total", left: 60, top: 440), .init(text: "7.75", left: 720, top: 440)
        ]))
        #expect(text == "Corner Cafe\n24/12/2026\n\nCoffee\t3.50\nCarrot cake\t4.25\nTotal\t7.75")
    }

    // Every angle a hand-held photo is likely to have. Small ones are the hardest to notice.
    @Test(arguments: Array(-8...8))
    func keepsPricesBesideTheirItemsOnATiltedReceipt(tilt: Int) async throws {
        var drawing = Drawing()
        drawing.size = CGSize(width: 1100, height: 1000)
        drawing.tilt = CGFloat(tilt)
        let text = try await read(drawing.image([
            .init(text: "Coffee", left: 150, top: 350), .init(text: "3.50", left: 850, top: 350),
            .init(text: "Carrot cake", left: 150, top: 420), .init(text: "4.25", left: 850, top: 420),
            .init(text: "Total", left: 150, top: 490), .init(text: "7.75", left: 850, top: 490)
        ]))
        // Tilted letters are sometimes misread, and differently on each version of macOS. What must
        // never happen is a price beside the wrong item, so look only at the parts that say which is which.
        let rows = text.split(separator: "\n")
        #expect(rows.count == 3)
        for (row, (item, price)) in zip(rows, [("offee", "50"), ("cake", "25"), ("otal", "75")]) {
            #expect(row.contains(item) && row.hasSuffix(price), "\(text)")
        }
    }

    @Test func emptyWallHasNoText() async throws {
        #expect(try await read(Drawing().image([])) == "")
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

@Suite struct TiltTests {
    /// Items on the left and prices on the right, on a photo with this slope. `errors` are added to
    /// what each line says about its own slope.
    private func receipt(slope: CGFloat, rows: Int = 4, errors: [CGFloat] = [0]) -> [Tilt.Sample] {
        (0..<rows).flatMap { row in
            [(CGFloat(0.1), CGFloat(0.2)), (0.8, 0.08)].enumerated().map { side, place in
                let middle = 0.3 + 0.07 * CGFloat(row) + slope * (place.0 + place.1 / 2)
                let error = errors[(row * 2 + side) % errors.count]
                return Tilt.Sample(
                    box: CGRect(x: place.0, y: middle - 0.024, width: place.1, height: 0.048), slope: slope + error
                )
            }
        }
    }

    @Test(arguments: [-0.15, -0.06, 0, 0.03, 0.06, 0.15])
    func survivesWhatShortWordsGetWrong(slope: Double) {
        // As large as the errors measured on real recognition of short words.
        for errors in [[0.06, 0.06], [-0.06, 0.02, -0.05], [0.05, -0.1]] as [[CGFloat]] {
            let found = Tilt.slope(of: receipt(slope: slope, errors: errors))
            #expect(abs(found - slope) < 0.02)
        }
    }

    @Test func oneColumnKeepsTheAngleOfItsLines() {
        let lines = (0..<5).map { row in
            Tilt.Sample(box: CGRect(x: 0.1, y: 0.1 * CGFloat(row), width: 0.6, height: 0.04), slope: 0.05)
        }
        #expect(abs(Tilt.slope(of: lines) - 0.05) < 0.001)
    }

    @Test func nothingIsNotTilted() {
        #expect(Tilt.slope(of: []) == 0)
    }
}
