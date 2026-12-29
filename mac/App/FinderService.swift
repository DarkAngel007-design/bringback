import AppKit
import AppModel

@MainActor
final class FinderService: NSObject {
    let delivery: FinderSend

    init(sending: SendModel) {
        delivery = FinderSend(sending: sending)
    }

    // AppKit calls NSMessage:userData:error: from the NSServices entry.
    @objc func sendToAndroid(
        _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let names = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        let files: [URL]
        // Finder can provide the whole selection as one legacy list of paths.
        if let paths = pasteboard.propertyList(forType: names) as? [String],
           paths.allSatisfy({ $0.hasPrefix("/") }) {
            files = paths.map { URL(filePath: $0, directoryHint: .notDirectory) }
        } else {
            files = pasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
            ) as? [URL] ?? []
        }
        if !delivery.accept(files) {
            error.pointee = "Select one or more files in Finder and try again."
        }
    }
}
