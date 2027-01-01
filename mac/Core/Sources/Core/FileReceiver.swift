import Foundation

/// Takes files from the paired phone, of any type and any size, and saves them in one folder.
///
/// The sender first offers a file with `POST /v1/files`. The answer says where to start, which is
/// past zero if part of it arrived earlier. The bytes follow with `PUT /v1/files/<file_id>`.
public actor FileReceiver {
    /// What to tell the person about a file on its way in.
    public enum Report: Equatable, Sendable {
        /// `progress` goes from 0 to 1, and is reported at most once per percent.
        case arriving(id: String, name: String, progress: Double)
        case saved(id: String, URL)
        case requested(URL, String)
        /// It stopped. The phone usually comes back and continues.
        case stopped(id: String)
    }

    private let folder: URL
    private let freeSpace: @Sendable (URL) throws -> Int64
    private let log: @Sendable (String) -> Void
    private let report: @Sendable (Report) -> Void
    private var arriving: [String: IncomingFile] = [:]

    /// Saved next to each arriving file, so it can continue after the app was closed.
    private struct Record: Codable, Equatable {
        let offer: FileOffer
        let device: Fingerprint
    }

    /// Left free, so a large file does not fill the disk to the last byte.
    private static let reserve: Int64 = 100_000_000
    private static let keepDays: TimeInterval = 7

    public init(
        folder: URL,
        freeSpace: @escaping @Sendable (URL) throws -> Int64 = FileReceiver.freeSpace,
        log: @escaping @Sendable (String) -> Void = { _ in },
        report: @escaping @Sendable (Report) -> Void = { _ in }
    ) throws {
        self.folder = folder
        self.freeSpace = freeSpace
        self.log = log
        self.report = report
        try FileManager.default.createDirectory(at: Self.waiting(in: folder), withIntermediateDirectories: true)
        try Self.tidy(folder)
    }

    public static func freeSpace(at folder: URL) throws -> Int64 {
        let values = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values.volumeAvailableCapacityForImportantUsage ?? 0
    }

    func answer(_ request: LinkRequest) async -> LinkReply {
        let upload = "/v1/files/"
        if request.method == "POST", request.path == "/v1/files" {
            guard let offer = await request.body.message().flatMap(FileOffer.init(json:)) else {
                return FileReply.badRequest.http
            }
            return await consider(offer, from: request.device).http
        }
        if request.method == "PUT", request.path.hasPrefix(upload) {
            let id = String(request.path.dropFirst(upload.count))
            guard let offset = request.headers.first(name: "upload-offset").flatMap(Int64.init) else {
                return FileReply.badRequest.http
            }
            return await take(id, from: offset, request: request)?.http ?? LinkReply(status: 404)
        }
        if request.method == "DELETE", request.path.hasPrefix(upload) {
            let isGone = await forget(String(request.path.dropFirst(upload.count)), from: request.device)
            return isGone ? LinkReply(status: 200, json: ["v": 1]) : LinkReply(status: 404)
        }
        return LinkReply(status: 404)
    }

    /// The sender's person has cancelled, so what has arrived is of no use. A finished file is never touched.
    private func forget(_ id: String, from device: Fingerprint) async -> Bool {
        guard (try? saved(id, "offer"))?.device == device else { return false }
        // First out of the list, so the older connection reports nothing more.
        _ = await arriving.removeValue(forKey: id)?.takeOver()
        do {
            try FileManager.default.removeItem(at: place(id))
        } catch {
            log("Could not remove a cancelled file: \(error)")
            return false
        }
        report(.stopped(id: id))
        return true
    }

    /// Decides whether to take a file, and from which byte.
    private func consider(_ offer: FileOffer, from device: Fingerprint) async -> FileReply {
        let record = Record(offer: offer, device: device)
        do {
            if let done = try saved(offer.fileID, "done") { return done == record ? .done : .badRequest }
            let file: IncomingFile
            if let known = arriving[offer.fileID] {
                guard try saved(offer.fileID, "offer") == record else { return .badRequest }
                file = known
            } else {
                file = try open(record)
                arriving[offer.fileID] = file
                try await file.pickUp()
            }
            _ = await file.takeOver()
            let start = await file.received
            let missing = offer.size - start + Self.reserve - (try freeSpace(folder))
            // An empty file always fits, and so does one that has fully arrived.
            if offer.size > start, missing > 0 { return .diskFull(missing: missing) }
            return .send(from: start)
        } catch {
            arriving[offer.fileID] = nil
            log("Could not prepare for a file: \(error)")
            return .couldNotSave
        }
    }

    /// Takes the bytes. Nil means the file was never offered.
    private func take(_ id: String, from offset: Int64, request: LinkRequest) async -> FileReply? {
        guard let file = arriving[id], (try? saved(id, "offer"))?.device == request.device else { return nil }
        let turn = await file.takeOver()
        let start = await file.received
        guard offset == start else { return .send(from: start) }
        do {
            var percent = -1
            while let piece = try await request.body.next() {
                let received = try await file.append(piece, turn: turn)
                let reached = Int(Double(received) / Double(file.offer.size) * 100)
                guard reached > percent, arriving[id] === file else { continue }
                percent = reached
                report(.arriving(id: id, name: file.offer.cleanName, progress: Double(reached) / 100))
            }
            guard await file.received == file.offer.size else { return .send(from: await file.received) }
            return try await finish(file, id, turn: turn)
        } catch IncomingFile.Failure.replaced {
            // The phone came back on a new connection, which reports from now on.
            return .send(from: await file.received)
        } catch IncomingFile.Failure.tooLong {
            report(.stopped(id: id))
            return .badRequest
        } catch where Self.isDiskFull(error) {
            report(.stopped(id: id))
            return .diskFull(missing: file.offer.size - (await file.received))
        } catch {
            // Usually the connection was lost. What arrived is kept, and the sender comes back.
            log("A file stopped arriving: \(error)")
            report(.stopped(id: id))
            return .send(from: await file.received)
        }
    }

    private func finish(_ file: IncomingFile, _ id: String, turn: Int) async throws -> FileReply {
        do {
            switch try await file.finish(turn: turn, in: folder) {
            case .damaged:
                log("A file arrived damaged and is being sent again")
                return .send(from: 0)
            case .saved(let url):
                arriving[id] = nil
                markDone(id)
                report(.saved(id: id, url))
                if let action = file.offer.shareAction { report(.requested(url, action)) }
                return .done
            }
        } catch IncomingFile.Failure.replaced {
            throw IncomingFile.Failure.replaced
        } catch {
            // It is closed by now, so the next try has to open it again. Everything that arrived is still there.
            if arriving[id] === file { arriving[id] = nil }
            throw error
        }
    }

    private static func isDiskFull(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { return true }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { return true }
        return error.underlyingErrors.contains(where: isDiskFull)
    }

    // MARK: Files on disk

    private static func waiting(in folder: URL) -> URL {
        folder.appending(path: ".arriving", directoryHint: .isDirectory)
    }

    // Safe as a path, because `FileOffer` allows only letters, digits, - and _ in an ID.
    private func place(_ id: String) -> URL {
        Self.waiting(in: folder).appending(path: id, directoryHint: .isDirectory)
    }

    private func open(_ record: Record) throws -> IncomingFile {
        let id = record.offer.fileID
        if let earlier = try saved(id, "offer") {
            // The same ID for a different file, or from a different phone, is never a continuation.
            guard earlier == record else { throw CocoaError(.fileWriteFileExists) }
        } else {
            try FileManager.default.createDirectory(at: place(id), withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: place(id).appending(path: "offer"), options: .atomic)
        }
        return try IncomingFile(offer: record.offer, folder: place(id))
    }

    private func saved(_ id: String, _ kind: String) throws -> Record? {
        guard FileOffer.isID(id, prefix: "file_") else { return nil }
        let file = place(id).appending(path: kind)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(Record.self, from: Data(contentsOf: file))
    }

    /// Remembers a finished file for a while. If our answer gets lost, the sender asks again, and
    /// must not end up sending a second copy.
    private func markDone(_ id: String) {
        do {
            let offer = place(id).appending(path: "offer")
            try FileManager.default.moveItem(at: offer, to: place(id).appending(path: "done"))
        } catch {
            // The file itself is saved, which is what matters to the person.
            log("Could not remember a finished file: \(error)")
        }
    }

    /// Call when files go to another folder from now on. Finished files stay, and the sender starts the rest again.
    public static func throwAwayHalves(in folder: URL) {
        // If the disk is gone, they are gone from here as well.
        try? FileManager.default.removeItem(at: waiting(in: folder))
    }

    /// Removes files that stopped arriving long ago.
    private static func tidy(_ folder: URL) throws {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let old = Date().addingTimeInterval(-keepDays * 86_400)
        let manager = FileManager.default
        for place in try manager.contentsOfDirectory(at: waiting(in: folder), includingPropertiesForKeys: keys) {
            let inside = try manager.contentsOfDirectory(at: place, includingPropertiesForKeys: keys)
            let changed = try (inside + [place]).compactMap {
                try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
            if let last = changed.max(), last < old { try manager.removeItem(at: place) }
        }
    }
}
