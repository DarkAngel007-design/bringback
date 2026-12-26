import DocumentWriter
import Foundation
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
