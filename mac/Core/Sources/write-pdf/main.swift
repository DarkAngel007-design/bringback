// Lays out a document as a PDF, for the agent.
//
//   write-pdf <file>    reads the document as JSON from standard input
//
// It writes {"v":1,"pages":2}, or {"v":1,"error":"..."} if it did not work. It never replaces a file.
import DocumentWriter
import Foundation

func answer(_ values: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: values.merging(["v": 1]) { old, _ in old })
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

guard CommandLine.arguments.count == 2 else {
    try answer(["error": "Give the file to write."])
    exit(2)
}
do {
    let document = try JSONDecoder().decode(Document.self, from: FileHandle.standardInput.readDataToEndOfFile())
    try answer(["pages": PDFWriter.write(document, to: URL(filePath: CommandLine.arguments[1]))])
} catch PDFWriterError.fileExists {
    try answer(["error": "There is already a file with this name."])
} catch PDFWriterError.brokenPhoto {
    try answer(["error": "A photo could not be added to the PDF."])
} catch is DecodingError {
    try answer(["error": "The document was not understood."])
} catch {
    try answer(["error": "The PDF could not be written."])
}
