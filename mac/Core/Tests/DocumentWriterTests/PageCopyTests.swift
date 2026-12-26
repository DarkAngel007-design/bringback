import AppKit
@testable import DocumentWriter
import Foundation
import PDFKit
import Testing

/// A page with printed lines, two written words, a ring and an arrow. Sizes are in pixels, from the
/// top left.
private struct Notebook {
    static let size = CGSize(width: 1200, height: 1600)
    static let word = CGRect(x: 200, y: 300, width: 330, height: 70)
    static let ring = CGRect(x: 700, y: 700, width: 220, height: 180)
    static let arrow = CGRect(x: 160, y: 270, width: 10, height: 160)
    static let printed = 1000.0

    static func photo(table: Bool = false) throws -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let canvas = try #require(CGContext(
            data: nil, width: 1200, height: 1600, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        canvas.translateBy(x: 0, y: 1600)
        canvas.scaleBy(x: 1, y: -1)
        canvas.setFillColor(CGColor(gray: 0.62, alpha: 1))
        canvas.fill(CGRect(origin: .zero, size: size))
        canvas.setFillColor(CGColor(gray: 0.36, alpha: 1))
        canvas.fill(CGRect(x: 0, y: printed, width: 1200, height: 3))
        canvas.setStrokeColor(CGColor(gray: 0.08, alpha: 1))
        canvas.setLineWidth(9)
        canvas.stroke(ring)
        canvas.setFillColor(CGColor(gray: 0.08, alpha: 1))
        canvas.fill(arrow)
        // Letters are drawn as upright and flat strokes, so that the test needs no font.
        for letter in 0..<6 {
            canvas.stroke(CGRect(x: word.minX + 10 + CGFloat(letter) * 54, y: word.minY + 12, width: 32, height: 44))
        }
        if table { canvas.fill(CGRect(x: 0, y: 0, width: 1200, height: 90)) }
        let data = NSMutableData()
        let writer = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, try #require(canvas.makeImage()), nil)
        #expect(CGImageDestinationFinalize(writer))
        return data as Data
    }

    static func parts(_ box: CGRect) -> [Double] {
        [box.minX / size.width, box.minY / size.height, box.width / size.width, box.height / size.height]
    }
}

@Suite final class PageCopyTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).pdf")

    deinit { try? FileManager.default.removeItem(at: file) }

    private func ink(table: Bool = false) throws -> Ink {
        let photo = try #require(try PDFWriter.image(from: Notebook.photo(table: table)))
        return try #require(Ink(photo))
    }

    /// The average ink in a part of the page, from 0 to 255.
    private func darkness(_ ink: Ink, _ part: CGRect) -> Double {
        var sum = 0
        for row in Int(part.minY)..<Int(part.maxY) {
            for column in Int(part.minX)..<Int(part.maxX) { sum += Int(ink.darkness[row * ink.width + column]) }
        }
        return Double(sum) / (part.width * part.height)
    }

    private let printed = CGRect(x: 300, y: 1000, width: 200, height: 3)
    private var side: CGRect { CGRect(x: Notebook.ring.minX - 2, y: 740, width: 4, height: 80) }

    @Test func paperGoesAndPrintedLinesFadeButInkStays() throws {
        let ink = try ink()
        #expect(darkness(ink, CGRect(x: 300, y: 1200, width: 300, height: 200)) < 2)
        #expect(darkness(ink, side) > 200)
        let line = darkness(ink, printed)
        #expect(line > 5 && line < 80, "\(line)")
    }

    @Test func onlyTheWordIsErased() throws {
        var ink = try ink()
        let before = darkness(ink, side)
        // The box is too large, as they often are, and reaches over the arrow.
        let box = CGRect(x: 150, y: 290, width: 390, height: 90)
        let isErased = ink.erase(box, slant: 0, except: [])
        #expect(isErased)
        ink.clean([(box, slant: 0)])
        #expect(darkness(ink, Notebook.word) < 2)
        #expect(darkness(ink, Notebook.arrow.insetBy(dx: 2, dy: 5)) > 200)
        #expect(darkness(ink, side) == before)
    }

    @Test func inkOfOtherLinesIsProtected() throws {
        var ink = try ink()
        let isErased = ink.erase(Notebook.word, slant: 0, except: [Notebook.word])
        #expect(!isErased)
        #expect(darkness(ink, Notebook.word) > 20)
    }

    @Test func nothingIsTypedOverADrawing() throws {
        var ink = try ink()
        // Only the upper half of the ring lies in this part, so most of the ink would stay.
        let part = CGRect(x: 690, y: 690, width: 240, height: 60)
        let isErased = ink.erase(part, slant: 0, except: [])
        #expect(!isErased)
        #expect(ink.strokes.allSatisfy { !$0.isErased })
    }

    @Test func tableAtTheEdgeIsTakenOut() throws {
        let ink = try ink(table: true)
        #expect(darkness(ink, CGRect(x: 200, y: 5, width: 800, height: 60)) < 5)
        #expect(darkness(ink, Notebook.word) > 20)
    }

    @Test func typedWordsAreRealTextInTheirPlace() throws {
        let piece = PageCopy.Piece(text: "glycogen", box: Notebook.parts(Notebook.word))
        let copy = PageCopy(photo: try Notebook.photo(), pieces: [piece])
        let paper = CGSize(width: 595, height: 842)
        let document = Document(title: "page", blocks: [], photos: [copy.photo], copies: [copy])
        #expect(try PDFWriter.write(document, to: file, paper: paper) == 2)
        let result = try #require(PDFDocument(url: file))
        let word = try #require(result.findString("glycogen").first)
        let page = try #require(word.pages.first)
        #expect(result.index(for: page) == 0)
        // The page is 523 points wide in the PDF, and starts at 36.
        let bounds = word.bounds(for: page)
        #expect(abs(bounds.minX - (36 + 523 * Notebook.word.minX / 1200)) < 4, "\(bounds)")
        #expect(bounds.maxX < 36 + 523 * Notebook.word.maxX / 1200 + 4, "\(bounds)")
    }

    @Test func brokenPhotoIsAClearError() {
        let copy = PageCopy(photo: Data("no photo".utf8), pieces: [])
        let document = Document(title: "page", blocks: [], copies: [copy])
        #expect(throws: PDFWriterError.brokenPhoto) { try PDFWriter.write(document, to: file) }
    }
}
