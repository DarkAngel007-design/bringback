import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

public enum QRCode {
    /// Draws `content` with one pixel per square and the empty border that scanners need.
    /// Scale it up without smoothing.
    public static func image(for content: Data) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = content
        // Survives about 15% damage, such as glare on the screen, and stays small.
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        let border = code.extent.insetBy(dx: -3, dy: -3)
        let onWhite = code.composited(over: CIImage(color: .white).cropped(to: border))
        return CIContext().createCGImage(onWhite, from: border)
    }
}
