import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares photos for a model that looks at them.
public enum PictureMaker {
    /// Handwriting is still clear at this size, and a larger picture was not read any better.
    public static let longestSide = 1600

    /// The photo as a JPEG, the right way up. Notes in the file, such as the place, are left out.
    public static func jpeg(of file: URL, longestSide: Int = PictureMaker.longestSide) throws -> Data {
        let image = try TextReader.upright(file, longestSide: longestSide)
        let size = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let colors = CGColorSpace(name: CGColorSpace.sRGB), let canvas = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colors, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw TextReaderError.notAnImage }
        // A JPEG has no see-through parts. They would turn black and hide dark writing.
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(size)
        canvas.draw(image, in: size)

        let data = NSMutableData()
        guard let flat = canvas.makeImage(),
              let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw TextReaderError.notAnImage }
        CGImageDestinationAddImage(writer, flat, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw TextReaderError.notAnImage }
        return data as Data
    }
}
