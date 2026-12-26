import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares photos for a model that looks at them.
public enum PictureMaker {
    /// Handwriting is still clear at this size, and a larger picture was not read any better.
    public static let longestSide = 1600

    /// The photo as a JPEG, turned so that its text is upright. Notes in the file, such as the place, are left out.
    public static func jpeg(of file: URL, longestSide: Int = PictureMaker.longestSide) throws -> Data {
        var image = try TextReader.upright(file, longestSide: longestSide)
        // Without an answer the photo stays as it is, which is right most of the time.
        if let lines = try? TextReader.recognize(image) {
            let size = CGSize(width: image.width, height: image.height)
            image = try Direction.turned(image, quarters: Direction.quarters(of: lines, in: size))
        }
        let canvas = TextReader.canvas(width: image.width, height: image.height)
        canvas?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))

        let data = NSMutableData()
        guard let flat = canvas?.makeImage(),
              let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw TextReaderError.notAnImage }
        CGImageDestinationAddImage(writer, flat, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw TextReaderError.notAnImage }
        return data as Data
    }
}
