import CoreGraphics
import Foundation
import Vision

/// Finds out which way up a photo of a page is. A phone held flat above a page often guesses wrong,
/// and a model that sees the page sideways skips lines and makes others up.
enum Direction {
    /// How many quarter turns to the right make the text upright, from 0 to 3.
    ///
    /// Every line votes with its length, so that a stray word in the margin decides nothing.
    static func quarters(of lines: [VNRecognizedTextObservation], in size: CGSize) -> Int {
        var votes = [0.0, 0, 0, 0]
        for line in lines {
            guard let text = line.topCandidates(1).first else { continue }
            let across = (line.topRight.x - line.topLeft.x) * size.width
            let upwards = (line.topRight.y - line.topLeft.y) * size.height
            let turn = Int((atan2(upwards, across) / (.pi / 2)).rounded())
            votes[(turn + 4) % 4] += Double(text.string.count) * Double(text.confidence)
        }
        guard let most = votes.max(), most > 0 else { return 0 }
        return votes.firstIndex(of: most) ?? 0
    }

    static func turned(_ image: CGImage, quarters: Int) throws -> CGImage {
        guard quarters != 0 else { return image }
        let isSideways = quarters % 2 == 1
        let (width, height) = isSideways ? (image.height, image.width) : (image.width, image.height)
        guard let canvas = TextReader.canvas(width: width, height: height) else { throw TextReaderError.notAnImage }
        canvas.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        canvas.rotate(by: -CGFloat(quarters) * .pi / 2)
        let (across, upwards) = (CGFloat(image.width), CGFloat(image.height))
        canvas.draw(image, in: CGRect(x: -across / 2, y: -upwards / 2, width: across, height: upwards))
        guard let result = canvas.makeImage() else { throw TextReaderError.notAnImage }
        return result
    }
}
