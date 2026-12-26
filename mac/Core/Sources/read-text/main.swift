// Reads the text in photos and writes it as JSON, for the agent.
//
//   read-text <photo> [<photo> ...]
//
// One result per photo, in the same order. A photo that cannot be read has an "error" and does not
// stop the others. Nothing is written anywhere else, and no network is used.
import Foundation
import TextReader

struct Result: Encodable {
    let file: String
    var text: String?
    var lines: [TextLine]?
    var error: String?
}

struct Output: Encodable {
    let v = 1
    let photos: [Result]
}

let photos = CommandLine.arguments.dropFirst().map { path in
    do {
        let read = try TextReader.read(URL(filePath: path))
        return Result(file: path, text: read.text, lines: read.lines)
    } catch TextReaderError.notAnImage {
        return Result(file: path, error: "This file is missing or is not a photo.")
    } catch {
        return Result(file: path, error: "The text could not be read: \(error.localizedDescription)")
    }
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
FileHandle.standardOutput.write(try encoder.encode(Output(photos: photos)) + Data("\n".utf8))
