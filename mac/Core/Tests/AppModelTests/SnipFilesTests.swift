import Foundation
import Testing
@testable import AppModel

@Suite struct SnipFilesTests {
    private let folder = URL.temporaryDirectory.appending(path: "SnipFilesTests-\(UUID())", directoryHint: .isDirectory)

    @Test func nothingOfThemStays() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let snips = SnipFiles(folder: folder)
        let time = Date(timeIntervalSince1970: 1_798_000_000)
        let files = try (0..<2).map { _ in try snips.keep(Data([1]), at: time) }
        #expect(files[0] != files[1] && files[0].lastPathComponent == files[1].lastPathComponent)
        #expect(files[0].lastPathComponent.wholeMatch(of: /Snip \d{4}-\d\d-\d\d at \d\d\.\d\d\.\d\d\.png/) != nil)
        #expect(snips.remove(files[0]))
        #expect(!FileManager.default.fileExists(atPath: files[0].deletingLastPathComponent().path))
        #expect(FileManager.default.fileExists(atPath: files[1].path))
        snips.removeAll()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    /// Everything that was sent comes past here, also the person's own files.
    @Test func otherFilesAreLeftAlone() throws {
        let other = URL.temporaryDirectory.appending(path: "SnipFilesTests-\(UUID()).txt")
        try Data([1]).write(to: other)
        defer { try? FileManager.default.removeItem(at: other) }
        #expect(!SnipFiles(folder: folder).remove(other))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }
}
