import CoreGraphics
import Foundation
import ImageIO
import Vision

/// A line of text and where it stands in the photo.
public struct TextLine: Codable, Equatable, Sendable {
    public let text: String
    /// From 0 to 1. Messy handwriting often scores 0.3 or 0.5.
    public let confidence: Double
    /// Position and size as parts of the photo, from 0 to 1, counted from the top left.
    public let box: CGRect
    /// How far the line sinks from its left end to its right end, as a part of the photo's height.
    public let slant: Double

    public init(text: String, confidence: Double, box: CGRect, slant: Double = 0) {
        self.text = text
        self.confidence = confidence
        self.box = box
        self.slant = slant
    }

    private enum CodingKeys: String, CodingKey { case text, confidence, box, slant }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        text = try values.decode(String.self, forKey: .text)
        confidence = try values.decode(Double.self, forKey: .confidence)
        let box = try values.decode([Double].self, forKey: .box)
        guard box.count == 4 else {
            throw DecodingError.dataCorruptedError(forKey: .box, in: values, debugDescription: "A box has four numbers")
        }
        self.box = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
        slant = try values.decodeIfPresent(Double.self, forKey: .slant) ?? 0
    }

    /// The box is written as [x, y, width, height].
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(text, forKey: .text)
        try values.encode((confidence * 1000).rounded() / 1000, forKey: .confidence)
        let numbers = [box.minX, box.minY, box.width, box.height].map { (Double($0) * 10_000).rounded() / 10_000 }
        try values.encode(numbers, forKey: .box)
        try values.encode((slant * 10_000).rounded() / 10_000, forKey: .slant)
    }
}

/// Everything that was read in one photo.
public struct PhotoText: Encodable, Equatable, Sendable {
    /// One line per row, with a tab between words that stand apart, and an empty line between blocks.
    public let text: String
    public let lines: [TextLine]

    init(blocks: [ReadingOrder.Block]) {
        text = blocks.map { block in
            block.map { $0.map(\.text).joined(separator: "\t") }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        lines = blocks.flatMap { $0.flatMap { $0 } }
    }
}

public enum TextReaderError: Error, Equatable {
    case notAnImage
}

/// Reads the text in photos with Apple's own recognition. It runs on this Mac and uses no network.
public enum TextReader {
    /// Large enough for small writing on a whiteboard, and small enough that an enormous image
    /// cannot use up the memory.
    static let longestSide = 6000

    /// Reads one photo. The lines are in the order a person would read them.
    public static func read(_ file: URL) throws -> PhotoText {
        var image = try upright(file)
        var results = try recognize(image)
        let quarters = Direction.quarters(of: results, in: CGSize(width: image.width, height: image.height))
        if quarters != 0 {
            image = try Direction.turned(image, quarters: quarters)
            results = try recognize(image)
        }
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let (lines, slope) = lines(from: results)
        return PhotoText(blocks: ReadingOrder.blocks(lines, aspect: aspect, slope: slope))
    }

    /// A white sheet to draw on. White, because see-through parts would turn black and hide dark writing.
    static func canvas(width: Int, height: Int) -> CGContext? {
        guard let colors = CGColorSpace(name: CGColorSpace.sRGB), let canvas = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colors, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return canvas
    }

    /// Loads the photo as the phone meant it. Phones often save photos sideways, with a note saying so.
    static func upright(_ file: URL, longestSide: Int = TextReader.longestSide) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw TextReaderError.notAnImage }
        return image
    }

    static func recognize(_ image: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    /// Also returns how far a line sinks from the left edge of the photo to the right edge, as a part
    /// of the photo's height. It is zero when the photo was taken straight.
    static func lines(from results: [VNRecognizedTextObservation]) -> (lines: [TextLine], slope: CGFloat) {
        let slope = Tilt.slope(of: results.filter { $0.topRight.x > $0.topLeft.x }.map { found in
            let (left, right) = (found.topLeft, found.topRight)
            // Vision counts from the bottom, so turn the height around.
            let box = found.boundingBox
            let fromTop = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            return Tilt.Sample(box: fromTop, slope: (left.y - right.y) / (right.x - left.x))
        })
        let lines: [TextLine] = results.compactMap { found in
            guard let best = found.topCandidates(1).first else { return nil }
            // Vision counts from the bottom left.
            let box = found.boundingBox
            let fromTop = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            return TextLine(
                text: best.string, confidence: Double(best.confidence), box: fromTop,
                slant: Double(found.topLeft.y - found.topRight.y)
            )
        }
        return (lines, slope)
    }
}
