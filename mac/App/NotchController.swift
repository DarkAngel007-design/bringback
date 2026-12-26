import AppKit
import AppModel
import SwiftUI

/// Owns the window at the top of the screen, and notices when the person starts dragging a file.
///
/// The window is always there but usually empty, and then lets every click through.
@MainActor
final class NotchController {
    /// The size while there is nothing to show, and while a file is being dragged. The second makes
    /// it easy to hit.
    private static let roomy = CGSize(width: 420, height: 200)

    private var sending: SendModel { models.sending }
    private let models: NotchModels
    private let window: NotchPanel
    private let shape = NotchShapeModel()
    private var monitors: [Any] = []
    /// The drag pasteboard keeps the last drag, so a new one is recognised by its count.
    private var lastDrag = NSPasteboard(name: .drag).changeCount

    /// `onSend` shows how files that were dropped for the phone go into the notch of this screen.
    init(models: NotchModels, onSend: @escaping ([URL], NSScreen?) async -> Void) {
        self.models = models
        window = NotchPanel(
            contentRect: CGRect(origin: .zero, size: Self.roomy),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        let view = NotchView(models: models, shape: shape) { [weak self] in
            self?.fit($0)
        } onTyping: { [window] in window.isTyping = $0 }
        let dropView = NotchDropView(rootView: view)
        dropView.onDrop = { [shape, window] files, target in
            switch target {
            case .phone:
                if models.pairing.pair != nil {
                    Task {
                        shape.swallows += 1
                        await onSend(files, window.screen)
                        shape.swallows -= 1
                    }
                }
                models.sending.add(files)
            case .agent: models.jobs.drop(files)
            }
        }
        dropView.onHover = { [shape] in shape.target = $0 }
        window.contentView = dropView
        place(on: Self.homeScreen)
        window.orderFrontRegardless()
        watchForDrags()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place(on: Self.homeScreen) }
        }
    }

    /// The screen with a notch if there is one, or else the main one.
    static var homeScreen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    private func place(on screen: NSScreen?) {
        guard let screen else { return }
        resize(to: window.frame.size, on: screen)
        let sides = (screen.auxiliaryTopLeftArea?.width ?? 0) + (screen.auxiliaryTopRightArea?.width ?? 0)
        shape.notch = screen.safeAreaInsets.top > 0
            ? CGSize(width: screen.frame.width - sides, height: screen.safeAreaInsets.top)
            : .zero
    }

    /// Makes the window as large as the panel, so it blocks no clicks beside it.
    private func fit(_ panel: CGSize?) {
        window.ignoresMouseEvents = panel == nil
        guard let screen = window.screen ?? Self.homeScreen else { return }
        resize(to: sending.isDragging ? Self.roomy : panel ?? Self.roomy, on: screen)
    }

    private func resize(to size: CGSize, on screen: NSScreen) {
        let origin = CGPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height)
        window.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    /// Mouse events can be watched without any permission. Key presses would need one.
    private func watchForDrags() {
        let dragged = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDragged() }
        }
        let released = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseReleased() }
        }
        monitors = [dragged, released].compactMap { $0 }
    }

    private func mouseDragged() {
        guard !sending.isDragging else { return }
        let drag = NSPasteboard(name: .drag)
        guard drag.changeCount != lastDrag, drag.types?.contains(.fileURL) == true else { return }
        let mouse = NSEvent.mouseLocation
        place(on: NSScreen.screens.first { $0.frame.contains(mouse) } ?? Self.homeScreen)
        sending.isDragging = true
    }

    private func mouseReleased() {
        lastDrag = NSPasteboard(name: .drag).changeCount
        guard sending.isDragging else { return }
        Task {
            // The drop itself arrives just after the button is released.
            try? await Task.sleep(for: .milliseconds(300))
            sending.isDragging = false
        }
    }
}

/// Takes the keyboard only while there is something to type, and without bringing the app to the front.
final class NotchPanel: NSPanel {
    var isTyping = false {
        didSet {
            guard isTyping != oldValue else { return }
            if isTyping {
                makeKey()
            } else if isKeyWindow {
                // Leaving the screen for a moment is what gives the keyboard back to the other app.
                orderOut(nil)
                orderFrontRegardless()
            }
        }
    }

    override var canBecomeKey: Bool { isTyping }
}

@MainActor @Observable
final class NotchShapeModel {
    /// The size of the real notch, or zero on a screen without one.
    var notch = CGSize.zero
    /// More than zero while files go into the notch. The panel makes room, because it would cover them.
    var swallows = 0
    /// The half that a file is held over.
    var target: DropTarget?
}
