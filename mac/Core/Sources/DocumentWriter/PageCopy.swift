import AppKit
import CoreText

/// A handwritten page to copy as it looks: typed words where the handwriting stood, and everything
/// else, such as drawings and arrows, as clean ink in its place.
public struct PageCopy: Decodable, Equatable, Sendable {
    /// Words to type in place of the handwriting in `box`.
    public struct Piece: Decodable, Equatable, Sendable {
        public let text: String
        /// Left, top, width and height, as parts of the photo.
        public let box: [Double]
        /// How many words stand to the left of the box, because Apple's recognition missed them.
        public let before: Int
        /// How far the line sinks from its left end to its right end, as a part of the photo's height.
        public let slant: Double

        public init(text: String, box: [Double], before: Int = 0, slant: Double = 0) {
            self.text = text
            self.box = box
            self.before = before
            self.slant = slant
        }
    }

    public let photo: Data
    public let pieces: [Piece]
    /// Where other lines stand, whose ink must stay.
    public let keep: [[Double]]

    public init(photo: Data, pieces: [Piece], keep: [[Double]] = []) {
        self.photo = photo
        self.pieces = pieces
        self.keep = keep
    }
}

extension PDFWriter {
    static func draw(_ copy: PageCopy, in context: CGContext, body: CGRect) throws {
        guard let photo = image(from: copy.photo), var ink = Ink(photo) else { throw PDFWriterError.brokenPhoto }
        var pieces: [PageCopy.Piece] = []
        var parts: [CGRect] = []
        let others = copy.keep.filter { $0.count == 4 }.map { inPixels($0, ink) }
        for piece in copy.pieces where piece.box.count == 4 && piece.box[2] > 0 && piece.box[3] > 0 {
            let part = place(piece, on: ink)
            let wider = part.insetBy(dx: -6 * ink.scale, dy: 0)
            // Typed words on top of handwriting are worse than handwriting alone.
            guard ink.erase(wider, slant: piece.slant * Double(ink.height), except: others) else { continue }
            pieces.append(piece)
            parts.append(part)
        }
        parts = parts.map { besideShafts($0, on: ink) }
        ink.clean(zip(pieces, parts).map { ($1, $0.slant * Double(ink.height)) })
        guard let page = ink.image() else { throw PDFWriterError.cannotWrite }
        let frame = draw(page, in: context, body: body)
        let scale = frame.width / CGFloat(ink.width)
        let largest = usualSize(pieces, parts) * 1.12
        for (piece, part) in zip(pieces, parts) {
            let size = min(largest, fitting(piece.text, part.width), room(for: part, among: parts))
            let line = typed(piece.text, size: size * scale)
            var (ascent, descent) = (CGFloat(0), CGFloat(0))
            CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            context.textPosition = CGPoint(
                x: frame.minX + part.minX * scale, y: frame.maxY - part.midY * scale - (ascent - descent) / 2
            )
            CTLineDraw(line, context)
        }
    }

    private static func inPixels(_ box: [Double], _ ink: Ink) -> CGRect {
        CGRect(
            x: box[0] * Double(ink.width), y: box[1] * Double(ink.height),
            width: box[2] * Double(ink.width), height: box[3] * Double(ink.height)
        )
    }

    /// The box in pixels, made wider to the left for the words that are missing in it.
    private static func place(_ piece: PageCopy.Piece, on ink: Ink) -> CGRect {
        var box = inPixels(piece.box, ink)
        let row = ink.strokes.dropFirst().filter { stroke in
            let middle = CGFloat(stroke.top + stroke.bottom) / 2
            return middle > box.minY && middle < box.maxY && stroke.area > Int(25 * ink.scale)
        }
        for _ in 0..<min(piece.before, 4) {
            let left = row.filter { CGFloat($0.right) <= box.minX + 4 }
            guard let nearest = left.max(by: { $0.right < $1.right }),
                  box.minX - CGFloat(nearest.right) < 0.05 * CGFloat(ink.width)
            else { break }
            // The other letters of the same word stand close by.
            var start = nearest.left
            while let next = left.filter({ $0.left < start && CGFloat(start - $0.right) < 0.21 * box.height })
                .min(by: { $0.left < $1.left }) { start = next.left }
            box = CGRect(x: CGFloat(start), y: box.minY, width: box.maxX - CGFloat(start), height: box.height)
        }
        return box
    }

    /// Starts the text to the right of an upright arrow that Apple's recognition took for a dash.
    private static func besideShafts(_ part: CGRect, on ink: Ink) -> CGRect {
        let shafts = ink.strokes.dropFirst().filter { stroke in
            !stroke.isErased && CGFloat(stroke.height) > 0.85 * part.height && stroke.height > 2 * stroke.width
                && CGFloat(stroke.left) > part.minX - 0.2 * part.height
                && CGFloat(stroke.right) < part.minX + 0.12 * part.width
                && CGFloat(stroke.top) < part.midY && CGFloat(stroke.bottom) > part.midY
        }
        guard let right = shafts.map(\.right).max() else { return part }
        let start = CGFloat(right) + 0.2 * part.height
        return CGRect(x: start, y: part.minY, width: part.maxX - start, height: part.height)
    }

    /// The largest size at which this line does not touch the lines above and below.
    private static func room(for part: CGRect, among parts: [CGRect]) -> CGFloat {
        let distances = parts.filter { $0 != part && $0.minX < part.maxX && $0.maxX > part.minX }
            .map { abs($0.midY - part.midY) }
        return max(14, (distances.min() ?? .infinity) * 0.9)
    }

    /// The size at which the text is as wide as the handwriting was.
    private static func fitting(_ text: String, _ width: CGFloat) -> CGFloat {
        let wide = CTLineGetTypographicBounds(typed(text, size: 100), nil, nil, nil)
        return max(12, width / max(1, CGFloat(wide)) * 100)
    }

    private static func usualSize(_ pieces: [PageCopy.Piece], _ parts: [CGRect]) -> CGFloat {
        let sizes = zip(pieces, parts).map { fitting($0.text, $1.width) }.sorted()
        return sizes.isEmpty ? 12 : sizes[sizes.count / 2]
    }

    private static func typed(_ text: String, size: CGFloat) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size),
            .foregroundColor: NSColor(red: 0.05, green: 0.15, blue: 0.5, alpha: 1)
        ]))
    }
}
