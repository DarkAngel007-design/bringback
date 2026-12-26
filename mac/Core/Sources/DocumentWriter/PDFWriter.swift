import AppKit
import CoreText

/// A simple document: a title, and then headings, paragraphs and points.
public struct Document: Decodable, Equatable, Sendable {
    public struct Block: Decodable, Equatable, Sendable {
        /// A drawing is made of letters, and every letter in it is equally wide.
        public enum Kind: String, Decodable, Sendable { case heading, paragraph, point, drawing }

        public let kind: Kind
        public let text: String

        public init(_ kind: Kind, _ text: String) {
            self.kind = kind
            self.text = text
        }
    }

    public let title: String
    public let blocks: [Block]

    public init(title: String, blocks: [Block]) {
        self.title = title
        self.blocks = blocks
    }
}

public enum PDFWriterError: Error, Equatable {
    case fileExists
    case cannotWrite
}

/// Lays out a document as a PDF with Apple's text engine, which brings fonts for every language.
/// The text in the PDF can be selected and searched.
public enum PDFWriter {
    /// A4, or US Letter where that is usual.
    public static var paper: CGSize {
        ["US", "CA", "MX"].contains(Locale.current.region?.identifier ?? "")
            ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
    }

    private static let margin: CGFloat = 64
    private static let footer: CGFloat = 36

    /// Writes the file and returns the number of pages. It never replaces a file.
    @discardableResult
    public static func write(_ document: Document, to file: URL, paper: CGSize = PDFWriter.paper) throws -> Int {
        let data = NSMutableData()
        var page = CGRect(origin: .zero, size: paper)
        let info = [kCGPDFContextTitle: document.title] as CFDictionary
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &page, info)
        else { throw PDFWriterError.cannotWrite }

        let text = layOut(document)
        let setter = CTFramesetterCreateWithAttributedString(text)
        let body = page.insetBy(dx: margin, dy: margin)
        var start = 0
        var pages = 0
        repeat {
            context.beginPDFPage(nil)
            let rest = CFRange(location: start, length: 0)
            let frame = CTFramesetterCreateFrame(setter, rest, CGPath(rect: body, transform: nil), nil)
            CTFrameDraw(frame, context)
            pages += 1
            draw(pageNumber: pages, in: context, paper: paper)
            context.endPDFPage()
            let shown = CTFrameGetVisibleStringRange(frame).length
            // One word too large for a page would otherwise go on for ever.
            guard shown > 0 else { throw PDFWriterError.cannotWrite }
            start += shown
        } while start < text.length
        context.closePDF()

        do {
            try (data as Data).write(to: file, options: .withoutOverwriting)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            throw PDFWriterError.fileExists
        } catch {
            throw PDFWriterError.cannotWrite
        }
        return pages
    }

    private static func layOut(_ document: Document) -> NSAttributedString {
        let result = NSMutableAttributedString()
        add(document.title, .systemFont(ofSize: 24, weight: .bold), before: 0, after: 10, to: result)
        for block in document.blocks {
            switch block.kind {
            case .heading:
                add(block.text, .systemFont(ofSize: 15, weight: .semibold), before: 16, after: 5, to: result)
            case .paragraph:
                add(block.text, .systemFont(ofSize: 11.5), before: 0, after: 7, to: result)
            case .drawing:
                add(block.text, .monospacedSystemFont(ofSize: 10.5, weight: .regular), before: 4, after: 9, to: result)
            case .point:
                add("•\t" + block.text, .systemFont(ofSize: 11.5), before: 0, after: 4, indent: 16, to: result)
            }
        }
        return result
    }

    private static func add(
        _ text: String, _ font: NSFont, before: CGFloat, after: CGFloat, indent: CGFloat = 0,
        to result: NSMutableAttributedString
    ) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = before
        style.paragraphSpacing = after
        style.lineHeightMultiple = 1.15
        // Right-to-left languages start on the right by themselves.
        style.baseWritingDirection = .natural
        if indent > 0 {
            style.headIndent = indent
            style.tabStops = [NSTextTab(textAlignment: .natural, location: indent)]
        }
        // A line break inside a block would start a new paragraph and lose the indent.
        let line = text.split(whereSeparator: \.isNewline).joined(separator: "\u{2028}") + "\n"
        result.append(NSAttributedString(string: line, attributes: [
            .font: font, .paragraphStyle: style, .foregroundColor: NSColor.black
        ]))
    }

    private static func draw(pageNumber: Int, in context: CGContext, paper: CGSize) {
        let number = NSAttributedString(string: String(pageNumber), attributes: [
            .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.gray
        ])
        let line = CTLineCreateWithAttributedString(number)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: (paper.width - width) / 2, y: footer)
        CTLineDraw(line, context)
    }
}
