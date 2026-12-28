import Foundation

/// Pictures of the screen on their way to the phone. None of them stays on this Mac.
public struct SnipFiles: Sendable {
    private let folder: URL

    public init(folder: URL = .temporaryDirectory.appending(path: "Snips", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    public func keep(_ picture: Data, at time: Date = .now) throws -> URL {
        // A folder for each, so that two in one second do not get into each other's way.
        let place = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let format = Date.VerbatimFormatStyle(
            format: """
            \(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \
            \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\
            \(second: .twoDigits)
            """,
            timeZone: .current, calendar: Calendar(identifier: .gregorian)
        )
        let file = place.appending(path: "Snip \(time.formatted(format)).png")
        try picture.write(to: file, options: .completeFileProtectionUnlessOpen)
        return file
    }

    /// Throws it away if it is one of these. False for every other file.
    public func remove(_ file: URL) -> Bool {
        let place = file.deletingLastPathComponent()
        guard place.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
        else { return false }
        try? FileManager.default.removeItem(at: place)
        return true
    }

    /// Those that never arrived. Call before the first one is made.
    public func removeAll() { try? FileManager.default.removeItem(at: folder) }
}
