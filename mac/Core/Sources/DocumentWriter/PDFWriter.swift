import AppKit
import CoreText
import ImageIO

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
    /// Pictures that each get a page of their own after the text. In JSON they are written as Base64.
    public let photos: [Data]
    /// Handwritten pages that are copied as they look. They come first.
    public let copies: [PageCopy]

    public init(title: String, blocks: [Block], photos: [Data] = [], copies: [PageCopy] = []) {
        self.title = title
        self.blocks = blocks
        self.photos = photos
        self.copies = copies
    }

    private enum CodingKeys: String, CodingKey { case title, blocks, photos, copies }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        blocks = try values.decode([Block].self, forKey: .blocks)
        photos = try values.decodeIfPresent([Data].self, forKey: .photos) ?? []
        copies = try values.decodeIfPresent([PageCopy].self, forKey: .copies) ?? []
    }
}

public enum PDFWriterError: Error, Equatable {
    case fileExists
    case brokenPhoto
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

        var pages = 0
        // Smaller margins than text has, because every bit of size helps to read handwriting.
        let wide = CGRect(x: 36, y: footer + 18, width: paper.width - 72, height: paper.height - footer - 18 - 40)
        for copy in document.copies {
            context.beginPDFPage(nil)
            pages += 1
            try draw(copy, in: context, body: wide)
            draw(pageNumber: pages, in: context, paper: paper)
            context.endPDFPage()
        }
        if document.copies.isEmpty || !document.blocks.isEmpty {
            pages = try drawText(of: document, in: context, page: page, after: pages)
        }
        for (number, photo) in document.photos.enumerated() {
            guard let image = image(from: photo) else { throw PDFWriterError.brokenPhoto }
            context.beginPDFPage(nil)
            pages += 1
            draw(image, in: context, body: wide)
            let label = document.photos.count == 1 ? "Photo" : "Photo \(number + 1) of \(document.photos.count)"
            drawSmall(label, at: paper.height - 28, in: context, paper: paper)
            draw(pageNumber: pages, in: context, paper: paper)
            context.endPDFPage()
        }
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

    static func image(from data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// Writes the title and all blocks, and returns the number of the last page.
    private static func drawText(
        of document: Document, in context: CGContext, page: CGRect, after earlier: Int
    ) throws -> Int {
        let text = layOut(document)
        let setter = CTFramesetterCreateWithAttributedString(text)
        let body = page.insetBy(dx: margin, dy: margin)
        var start = 0
        var pages = earlier
        repeat {
            context.beginPDFPage(nil)
            let rest = CFRange(location: start, length: 0)
            let frame = CTFramesetterCreateFrame(setter, rest, CGPath(rect: body, transform: nil), nil)
            CTFrameDraw(frame, context)
            pages += 1
            draw(pageNumber: pages, in: context, paper: page.size)
            context.endPDFPage()
            let shown = CTFrameGetVisibleStringRange(frame).length
            // One word too large for a page would otherwise go on for ever.
            guard shown > 0 else { throw PDFWriterError.cannotWrite }
            start += shown
        } while start < text.length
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

    /// As large as it fits, in the middle, and never stretched. Returns where it is.
    @discardableResult
    static func draw(_ image: CGImage, in context: CGContext, body: CGRect) -> CGRect {
        let scale = min(body.width / CGFloat(image.width), body.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.interpolationQuality = .high
        let frame = CGRect(
            x: body.midX - size.width / 2, y: body.midY - size.height / 2, width: size.width, height: size.height
        )
        context.draw(image, in: frame)
        return frame
    }

    private static func draw(pageNumber: Int, in context: CGContext, paper: CGSize) {
        drawSmall(String(pageNumber), at: footer, in: context, paper: paper)
    }

    private static func drawSmall(_ text: String, at height: CGFloat, in context: CGContext, paper: CGSize) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.gray
        ]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: (paper.width - width) / 2, y: height)
        CTLineDraw(line, context)
    }
}
