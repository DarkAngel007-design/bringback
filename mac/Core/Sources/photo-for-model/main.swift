// Prepares a photo for a model that looks at it: upright, not too large, and as a JPEG.
//
//   photo-for-model <photo> <longest side in pixels>
//
// It writes {"v":1,"jpeg":"<base64>"}, or {"v":1,"error":"..."}. The photo itself is not changed.
import Foundation
import TextReader

func answer(_ key: String, _ value: String) throws {
    let data = try JSONSerialization.data(withJSONObject: ["v": 1, key: value])
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

guard CommandLine.arguments.count == 3, let side = Int(CommandLine.arguments[2]), side > 0 else {
    try answer("error", "Give one photo and a size.")
    exit(2)
}
do {
    let jpeg = try PictureMaker.jpeg(of: URL(filePath: CommandLine.arguments[1]), longestSide: side)
    try answer("jpeg", jpeg.base64EncodedString())
} catch {
    try answer("error", "This file is missing or is not a photo.")
}
