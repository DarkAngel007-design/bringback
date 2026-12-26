import AppKit
import DocumentWriter
import Foundation
import ImageIO
import PDFKit
import Testing

@Suite final class PDFWriterTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Documents \(UUID())")
    private var file: URL { folder.appending(path: "notes.pdf") }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The words in the PDF, as someone would get them by selecting everything.
    private func words() throws -> String {
        let text = try #require(PDFDocument(url: file)?.string)
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test func everythingIsInTheFileAsText() throws {
        let pages = try PDFWriter.write(Document(title: "Project kickoff", blocks: [
            .init(.heading, "Tasks"), .init(.point, "Tom sends the offer"), .init(.paragraph, "See you soon.")
        ]), to: file)
        #expect(pages == 1)
        #expect(try words() == "Project kickoff Tasks • Tom sends the offer See you soon. 1")
        #expect(PDFDocument(url: file)?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
            == "Project kickoff")
    }

    @Test(arguments: ["Straße für Zoë", "会议记录", "बैठक के नोट्स", "Заметки", "café ☕"])
    func otherLanguagesAreWritten(title: String) throws {
        try PDFWriter.write(Document(title: title, blocks: []), to: file)
        // Some scripts are stored in pieces, so compare only that every page has text to select.
        #expect(try words().count > 2)
    }

    @Test func longDocumentsContinueOnTheNextPageWithoutLosingAnything() throws {
        let points = (1...200).map { Document.Block(.point, "Point number \($0) of a very long list") }
        let pages = try PDFWriter.write(Document(title: "Long", blocks: points), to: file)
        #expect(pages > 3)
        #expect(PDFDocument(url: file)?.pageCount == pages)
        let text = try words()
        for number in 1...200 { #expect(text.contains("Point number \(number) of")) }
    }

    @Test func drawingKeepsItsLinesAndSpaces() throws {
        try PDFWriter.write(Document(title: "Sugar", blocks: [
            .init(.point, "Glucose"), .init(.drawing, "    CHO\n    |\nH - C - OH")
        ]), to: file)
        let document = try #require(PDFDocument(url: file))
        // The upright line stands exactly under the C and above the other C.
        let across = try ["CHO", "|", "C - OH"].map { part in
            let found = try #require(document.findString(part).first)
            return found.bounds(for: try #require(found.pages.first)).minX.rounded()
        }
        #expect(Set(across).count == 1, "\(across)")
    }

    private func photo(width: Int, height: Int) throws -> Data {
        let canvas = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        canvas.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let writer = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, try #require(canvas.makeImage()), nil)
        #expect(CGImageDestinationFinalize(writer))
        return data as Data
    }

    /// The part of the page that the red photo covers, in points.
    private func redPart(ofPage number: Int) throws -> CGRect {
        let page = try #require(PDFDocument(url: file)?.page(at: number))
        let bounds = page.bounds(for: .mediaBox)
        let picture = try #require(page.thumbnail(of: bounds.size, for: .mediaBox).tiffRepresentation)
        let pixels = try #require(NSBitmapImageRep(data: picture))
        let scale = CGFloat(pixels.pixelsWide) / bounds.width
        var part = CGRect.null
        for left in stride(from: 0, to: pixels.pixelsWide, by: 2) {
            for top in stride(from: 0, to: pixels.pixelsHigh, by: 2) {
                guard let color = pixels.colorAt(x: left, y: top), color.redComponent > 0.8, color.greenComponent < 0.3
                else { continue }
                part = part.union(CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale, width: 1, height: 1))
            }
        }
        return part
    }

    @Test func photosFollowTheTextAndKeepTheirShape() throws {
        let document = Document(title: "Sugar", blocks: [.init(.point, "Glucose")], photos: [
            try photo(width: 600, height: 800), try photo(width: 1600, height: 400)
        ])
        let paper = CGSize(width: 595, height: 842)
        #expect(try PDFWriter.write(document, to: file, paper: paper) == 3)
        #expect(try words() == "Sugar • Glucose 1 Photo 1 of 2 2 Photo 2 of 2 3")
        for (page, shape) in [(1, 600.0 / 800), (2, 1600.0 / 400)] {
            let part = try redPart(ofPage: page)
            #expect(abs(part.width / part.height - shape) < shape * 0.03, "\(part)")
            #expect(part.minX >= 34 && part.maxX <= 561 && part.minY >= 38 && part.maxY <= 790, "\(part)")
        }
    }

    @Test func brokenPhotoLeavesNoFileBehind() {
        let document = Document(title: "Sugar", blocks: [], photos: [Data("no photo".utf8)])
        #expect(throws: PDFWriterError.brokenPhoto) { try PDFWriter.write(document, to: file) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func neverReplacesAFile() throws {
        try Data("precious".utf8).write(to: file)
        #expect(throws: PDFWriterError.fileExists) {
            try PDFWriter.write(Document(title: "New", blocks: []), to: file)
        }
        #expect(try Data(contentsOf: file) == Data("precious".utf8))
    }

    @Test func missingFolderIsAClearError() {
        #expect(throws: PDFWriterError.cannotWrite) {
            try PDFWriter.write(Document(title: "New", blocks: []), to: folder.appending(path: "gone/notes.pdf"))
        }
    }
}
