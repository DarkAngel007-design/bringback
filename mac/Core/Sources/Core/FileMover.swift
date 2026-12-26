import Foundation

public enum FileMover {
    /// Never replaces a file: "photo.jpg" becomes "photo 2.jpg" if the name is taken.
    public static func move(_ file: URL, to folder: URL, named name: String) throws -> URL {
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
            if errno == EXDEV { return try moveToAnotherDisk(file, to: folder, named: name) }
            guard errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        throw POSIXError(.EEXIST)
    }

    /// A file cannot be renamed onto another disk. Copy it there under a hidden name first, so that a
    /// half-copied file never looks finished.
    private static func moveToAnotherDisk(_ file: URL, to folder: URL, named name: String) throws -> URL {
        let copy = folder.appending(path: ".moving-\(UUID().uuidString)", directoryHint: .notDirectory)
        do {
            try FileManager.default.copyItem(at: file, to: copy)
            let target = try move(copy, to: folder, named: name)
            try FileManager.default.removeItem(at: file)
            return target
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }
}
