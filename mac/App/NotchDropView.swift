import AppKit
import SwiftUI

/// Takes files dropped on the notch.
///
/// It uses AppKit's own drag handling, because SwiftUI's does not register itself in a floating
/// window like this one.
final class NotchDropView: NSHostingView<NotchView> {
    var onDrop: ([URL]) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }

    required init(rootView: NotchView) {
        super.init(rootView: rootView)
        // The controller decides how large the window is.
        sizingOptions = []
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("This view is only made in code") }

    /// Buttons work on the first click, even though the app is not in front.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func files(in drag: any NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let found = drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options)
        return found as? [URL] ?? []
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !files(in: sender).isEmpty else { return [] }
        onHover(true)
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { onHover(false) }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onHover(false)
        let files = files(in: sender)
        guard !files.isEmpty else { return false }
        onDrop(files)
        return true
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {}
}
