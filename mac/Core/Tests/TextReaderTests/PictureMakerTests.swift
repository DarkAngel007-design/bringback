import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TextReader

@Suite final class PictureMakerTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).photo")

    deinit { try? FileManager.default.removeItem(at: file) }

    private func open(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.jpeg")
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func picture() async throws -> CGImage {
        let file = file
        return try open(await Photos.alone { try PictureMaker.jpeg(of: file, longestSide: 1600) })
    }

    private func brightness(of image: CGImage) throws -> UInt8 {
        var pixel: [UInt8] = [0]
        let canvas = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[0]
    }

    @Test func largePhotoIsMadeSmaller() async throws {
        var drawing = Drawing()
        drawing.size = CGSize(width: 4000, height: 3000)
        try Drawing.save(drawing.image([]), to: file, as: .jpeg)
        let picture = try await picture()
        #expect(picture.width == 1600)
        #expect(picture.height == 1200)
    }

    @Test(arguments: [(1000, 1600), (500, 1000)])
    func smallPhotoIsEnlargedUpToTwice(side: Int, result: Int) async throws {
        var drawing = Drawing()
        drawing.size = CGSize(width: side, height: side / 2)
        try Drawing.save(drawing.image([]), to: file, as: .jpeg)
        let picture = try await picture()
        #expect(picture.width == result)
        #expect(picture.height == result / 2)
    }

    @Test func photoThatIsStoredSidewaysIsTurned() async throws {
        var drawing = Drawing()
        drawing.size = CGSize(width: 900, height: 600)
        try Drawing.save(Drawing.sideways(drawing.image([])), to: file, as: .jpeg, orientation: 6)
        let picture = try await picture()
        #expect(picture.width > picture.height)
    }

    /// The phone says nothing here, so only the writing tells which way is up.
    @Test(arguments: 0...3) func pageIsTurnedUntilItsTextIsUpright(quarters: Int) async throws {
        var drawing = Drawing()
        drawing.size = CGSize(width: 1200, height: 800)
        let page = try drawing.image([
            .init(text: "Glycogen is stored", left: 100, top: 100), .init(text: "in the liver", left: 100, top: 200)
        ])
        try Drawing.save(Direction.turned(page, quarters: quarters), to: file, as: .jpeg)
        let picture = try await picture()
        #expect(picture.width > picture.height)
        let lines = try await Photos.alone { try TextReader.recognize(picture) }
        #expect(Direction.quarters(of: lines, in: CGSize(width: picture.width, height: picture.height)) == 0)
        #expect(lines.first?.topCandidates(1).first?.string == "Glycogen is stored")
        // The second reader turns the page too.
        let file = file
        #expect(try await Photos.alone { try TextReader.read(file).text } == "Glycogen is stored\nin the liver")
    }

    @Test func seeThroughPartsBecomeWhite() async throws {
        let canvas = try #require(CGContext(
            data: nil, width: 50, height: 50, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        try Drawing.save(#require(canvas.makeImage()), to: file, as: .png)
        #expect(try await brightness(of: picture()) > 250)
    }

    @Test func otherFilesAreRefused() throws {
        try Data("not a photo".utf8).write(to: file)
        #expect(throws: TextReaderError.notAnImage) { try PictureMaker.jpeg(of: file, longestSide: 1600) }
    }
}
