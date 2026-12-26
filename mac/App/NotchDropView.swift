import AppKit
import SwiftUI

enum DropTarget { case phone, agent }

/// Takes files dropped on the notch.
///
/// It uses AppKit's own drag handling, because SwiftUI's does not register itself in a floating
/// window like this one.
final class NotchDropView: NSHostingView<NotchView> {
    var onDrop: ([URL], DropTarget) -> Void = { _, _ in }
    var onHover: (DropTarget?) -> Void = { _ in }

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
        onHover(target(of: sender))
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        onHover(target(of: sender))
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { onHover(nil) }

    /// The panel has two halves. The left one is the phone, and the right one is the agent.
    private func target(of drag: any NSDraggingInfo) -> DropTarget {
        convert(drag.draggingLocation, from: nil).x < bounds.midX ? .phone : .agent
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onHover(nil)
        let files = files(in: sender)
        guard !files.isEmpty else { return false }
        onDrop(files, target(of: sender))
        return true
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {}
}
