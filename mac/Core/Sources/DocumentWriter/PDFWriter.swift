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

    public init(title: String, blocks: [Block], photos: [Data] = []) {
        self.title = title
        self.blocks = blocks
        self.photos = photos
    }

    private enum CodingKeys: String, CodingKey { case title, blocks, photos }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        blocks = try values.decode([Block].self, forKey: .blocks)
        photos = try values.decodeIfPresent([Data].self, forKey: .photos) ?? []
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
        for (number, photo) in document.photos.enumerated() {
            guard let source = CGImageSourceCreateWithData(photo as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { throw PDFWriterError.brokenPhoto }
            context.beginPDFPage(nil)
            pages += 1
            // Smaller margins than the text has, because every bit of size helps to read handwriting.
            draw(image, in: context, body: CGRect(
                x: 36, y: footer + 18, width: paper.width - 72, height: paper.height - footer - 18 - 40
            ))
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

    /// As large as it fits, in the middle, and never stretched.
    private static func draw(_ image: CGImage, in context: CGContext, body: CGRect) {
        let scale = min(body.width / CGFloat(image.width), body.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(
            x: body.midX - size.width / 2, y: body.midY - size.height / 2, width: size.width, height: size.height
        ))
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
