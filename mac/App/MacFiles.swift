import CoreServices
import Foundation
import AppModel
import UniformTypeIdentifiers

/// Finds the person's documents with Spotlight. It only looks, and only in these folders.
actor MacFiles {
    static let folders = [URL.desktopDirectory, .documentsDirectory, .downloadsDirectory]

    /// What somebody means by "a file". Programs and scripts are missing on purpose, because opening one runs it.
    private static let kinds: [UTType] = [
        .image, .audiovisualContent, .pdf, .compositeContent, .presentation, .spreadsheet, .plainText, .rtf, .epub, .zip
    ]
    private static let never: [UTType] = [.sourceCode, .script, .executable, .html]

    /// Folders in folders, for looking without Spotlight.
    private static let deepest = 2

    private let folders: [URL]
    private var hasAsked = false

    init(folders: [URL] = MacFiles.folders) { self.folders = folders }

    func find(_ words: String) -> FoundFiles {
        let parts = FileWords.split(words).map(FileWords.single)
        guard !parts.isEmpty else { return .none }
        askOnce()
        let known = search(parts.map { "kMDItemFSName == \"*\($0)*\"cd" })
        let named = FileWords.best(Array(Set(known + listed { FileWords.fits($0, words) })), for: words)
        if !named.isEmpty { return FoundFiles(named, isByName: true) }
        let close = listed { FileWords.isClose($0, words) }
        if !close.isEmpty { return FoundFiles(FileWords.newest(close), isByName: false, isClose: true) }
        let inside = search(parts.map { "kMDItemTextContent == \"\($0)*\"cd" })
        return FoundFiles(FileWords.newest(inside), isByName: false)
    }

    /// Looked at again right before a file is used, because it may have been swapped for a link in the meantime.
    static func mayUse(_ file: URL, in folders: [URL] = MacFiles.folders) -> Bool {
        let real = file.resolvingSymlinksInPath()
        guard folders.contains(where: { real.path.hasPrefix($0.resolvingSymlinksInPath().path + "/") }),
              let values = try? real.resourceValues(forKeys: [.isRegularFileKey, .isPackageKey, .contentTypeKey]),
              values.isRegularFile == true || values.isPackage == true, let type = values.contentType
        else { return false }
        return kinds.contains { type.conforms(to: $0) } && !never.contains { type.conforms(to: $0) }
    }

    /// macOS asks the person about each folder when it is opened for the first time. Spotlight alone would leave
    /// it out without a word.
    private func askOnce() {
        guard !hasAsked else { return }
        hasAsked = true
        for folder in folders { _ = try? FileManager.default.contentsOfDirectory(atPath: folder.path) }
    }

    private func search(_ conditions: [String]) -> [FoundFile] {
        let text = conditions.joined(separator: " && ")
        guard let query = MDQueryCreate(nil, text as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, folders.map(\.path) as CFArray, 0)
        MDQuerySetMaxCount(query, 1_000)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let pointer = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(pointer).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { return nil }
            return isPartOfSomething(path) ? nil : found(URL(filePath: path))
        }
    }

    /// Spotlight can take minutes to notice a file that has just been downloaded. So this also looks by itself, but
    /// only near the top, where new files are.
    private func listed(_ isWanted: (String) -> Bool) -> [FoundFile] {
        folders.flatMap { folder -> [FoundFile] in
            let all = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
            var fitting: [FoundFile] = []
            while let url = all?.nextObject() as? URL {
                if all?.level == Self.deepest { all?.skipDescendants() }
                // Only the name at first, because looking at every file takes long.
                if isWanted(url.lastPathComponent), let file = found(url) { fitting.append(file) }
            }
            return fitting
        }
    }

    private func found(_ url: URL) -> FoundFile? {
        // The same file can be reached in two ways, and has to be the same in both.
        let url = URL(filePath: url.standardizedFileURL.path)
        guard Self.mayUse(url, in: folders) else { return nil }
        let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return FoundFile(url: url, date: date ?? .distantPast)
    }

    /// Hidden files, and those that belong to a program and not to the person.
    private func isPartOfSomething(_ path: String) -> Bool {
        let folders = path.split(separator: "/").dropLast()
        return path.contains("/.") || folders.contains { $0 == "node_modules" || $0.hasSuffix(".app") }
    }
}
