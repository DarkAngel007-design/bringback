import Core
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// One picture of a part of a display, as sharp as the display itself.
public enum MacSnip {
    /// The picture as PNG. What a phone does not get to see on a display is not in it either.
    @MainActor public static func take(_ request: SnipRequest) async throws -> Data {
        let display = try await PhoneScreen.find(MacDisplays.id(request.display))
        let filter = SCContentFilter(
            display: display, excludingWindows: try await PhoneScreen.windows(PhoneScreen.leftOut)
        )
        let part = part(request.area, of: display.frame.size)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = part
        let scale = Double(filter.pointPixelScale)
        configuration.width = max(1, Int((part.width * scale).rounded()))
        configuration.height = max(1, Int((part.height * scale).rounded()))
        configuration.captureResolution = .best
        configuration.showsCursor = false
        let picture = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return try png(picture)
    }

    /// In points, and on whole ones, so that nothing is blurred.
    static func part(_ area: CGRect, of size: CGSize) -> CGRect {
        CGRect(
            x: area.minX * size.width, y: area.minY * size.height,
            width: area.width * size.width, height: area.height * size.height
        ).integral.intersection(CGRect(origin: .zero, size: size))
    }

    private static func png(_ picture: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw PhoneScreen.Failure(what: "macOS cannot write a PNG") }
        CGImageDestinationAddImage(file, picture, nil)
        guard CGImageDestinationFinalize(file) else {
            throw PhoneScreen.Failure(what: "macOS could not write the picture")
        }
        return data as Data
    }
}
