import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws photos to read, so that no pictures need to be kept in the repository.
struct Drawing {
    var size = CGSize(width: 1600, height: 1200)
    var paper = CGColor(gray: 1, alpha: 1)
    var ink = CGColor(gray: 0.1, alpha: 1)
    var font = "Helvetica"
    /// In degrees, for a photo that was not taken quite straight.
    var tilt: CGFloat = 0

    struct Words {
        let text: String
        let left: CGFloat
        let top: CGFloat
        var height: CGFloat = 48
    }

    func image(_ words: [Words]) throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }
        context.setFillColor(paper)
        context.fill(CGRect(origin: .zero, size: size))
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: tilt * .pi / 180)
        context.translateBy(x: -size.width / 2, y: -size.height / 2)
        for word in words {
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: CTFontCreateWithName(font as CFString, word.height, nil),
                kCTForegroundColorAttributeName: ink
            ]
            guard let text = CFAttributedStringCreate(nil, word.text as CFString, attributes as CFDictionary) else {
                throw CocoaError(.fileWriteUnknown)
            }
            context.textPosition = CGPoint(x: word.left, y: size.height - word.top - word.height)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    /// `orientation` is the note a phone adds when the photo is stored sideways.
    static func save(_ image: CGImage, to file: URL, as type: UTType, orientation: Int = 1) throws {
        guard let target = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(target, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Turns the pixels a quarter to the left, as a phone held upright stores them.
    static func sideways(_ image: CGImage) throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: image.height, height: image.width, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }
        context.translateBy(x: CGFloat(image.height), y: 0)
        context.rotate(by: .pi / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let turned = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return turned
    }
}
