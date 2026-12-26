import Crypto
import Foundation
import NIOCore

/// A file that is still arriving. Its bytes are kept in a hidden folder, so a half-finished file
/// never looks like a real one.
actor IncomingFile {
    enum Failure: Error {
        /// A newer connection has taken over this file.
        case replaced
        case tooLong
    }

    enum Result {
        case saved(URL)
        case damaged
    }

    nonisolated let offer: FileOffer
    private let folder: URL
    private var bytes: FileHandle
    private var hash = SHA256()
    private var turn = 0
    private(set) var received: Int64 = 0

    private static func data(in folder: URL) -> URL { folder.appending(path: "data") }

    init(offer: FileOffer, folder: URL) throws {
        self.offer = offer
        self.folder = folder
        let data = Self.data(in: folder)
        if !FileManager.default.fileExists(atPath: data.path) {
            guard FileManager.default.createFile(atPath: data.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        bytes = try FileHandle(forUpdating: data)
    }

    /// Reads what arrived before the app was closed, so the file can continue from there.
    func pickUp() throws {
        try bytes.seek(toOffset: 0)
        (hash, received) = (SHA256(), 0)
        while let piece = try bytes.readPiece(upTo: 1_048_576) {
            hash.update(data: piece)
            received += Int64(piece.count)
        }
        if received > offer.size { try startAgain() }
    }

    /// Stops any earlier connection from writing, because the sender has come back on a new one.
    func takeOver() -> Int {
        turn += 1
        return turn
    }

    /// Returns how much has arrived in total.
    func append(_ piece: ByteBuffer, turn: Int) throws -> Int64 {
        guard turn == self.turn else { throw Failure.replaced }
        guard received + Int64(piece.readableBytes) <= offer.size else { throw Failure.tooLong }
        let data = Data(piece.readableBytesView)
        do {
            try bytes.write(contentsOf: data)
        } catch {
            // Part of the piece may have been written. Go back, so that the file, the count and
            // the hash agree.
            try? bytes.truncate(atOffset: UInt64(received))
            throw error
        }
        hash.update(data: data)
        received += Int64(data.count)
        return received
    }

    /// Checks the whole file and moves it to `destination`, next to any file with the same name.
    func finish(turn: Int, in destination: URL) throws -> Result {
        guard turn == self.turn else { throw Failure.replaced }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == offer.sha256 else {
            try startAgain()
            return .damaged
        }
        try bytes.synchronize()
        try bytes.close()
        var data = Self.data(in: folder)
        // As AirDrop does, so macOS checks an app before it is opened for the first time.
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineAgentNameKey as String: AppInfo.name,
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload
        ]
        try data.setResourceValues(values)
        return .saved(try Self.move(data, to: destination, named: offer.name))
    }

    private func startAgain() throws {
        try bytes.truncate(atOffset: 0)
        (hash, received) = (SHA256(), 0)
    }

    /// Never replaces a file: "photo.jpg" becomes "photo 2.jpg" if the name is taken.
    static func move(_ file: URL, to folder: URL, named name: String) throws -> URL {
        let ending = (name as NSString).pathExtension
        let base = ending.isEmpty ? name : (name as NSString).deletingPathExtension
        for number in 1... {
            let suffix = (number == 1 ? "" : " \(number)") + (ending.isEmpty ? "" : ".\(ending)")
            // macOS allows 255 bytes, and an emoji or accented letter takes several.
            var short = base
            while (short + suffix).utf8.count > 255, !short.isEmpty { short.removeLast() }
            let target = folder.appending(path: short + suffix, directoryHint: .notDirectory)
            // Fails if the name exists, with no gap in which another file could appear.
            if renamex_np(file.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            guard errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        throw POSIXError(.EEXIST)
    }
}
