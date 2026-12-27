import Core
import Foundation

/// Takes the phone's screen in place of a window, counts what arrives, and can keep it in a file.
actor Screens {
    private var isWanted = false
    private var counts: [String: Int] = [:]
    private var file: FileHandle?

    func want(_ isWanted: Bool, file path: String?) throws {
        self.isWanted = isWanted
        guard isWanted else { return }
        counts = [:]
        file = nil
        if let path {
            FileManager.default.createFile(atPath: path, contents: nil)
            file = try FileHandle(forWritingTo: URL(filePath: path))
        }
    }

    var seen: [String: Int] { counts }

    func take(_ feed: ScreenFeed) async -> Bool {
        guard isWanted else { return false }
        counts["started", default: 0] += 1
        while isWanted, let part = await feed.next() {
            counts["\(part.kind)", default: 0] += 1
            try? file?.write(contentsOf: part.data)
        }
        counts["ended", default: 0] += 1
        return true
    }
}
