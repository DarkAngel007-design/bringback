import AppKit
import AppModel
import AVFoundation
import Core

/// The window with the phone's screen. It opens with the first picture, and closing it stops the phone.
@MainActor
final class ScreenWindow: NSObject, NSWindowDelegate {
    private let screen: ScreenModel
    private let name: () -> String?
    private var pictures = ScreenPictures()
    private var window: NSWindow?
    private let view = ScreenView()

    init(screen: ScreenModel, name: @escaping () -> String?) {
        self.screen = screen
        self.name = name
        super.init()
        screen.onPart = { [weak self] in self?.draw($0) }
        screen.onEnd = { [weak self] in self?.end() }
    }

    private func draw(_ part: ScreenPart) {
        let sample = pictures.sample(for: part)
        if part.kind == .setup, let size = pictures.size { fit(size) }
        guard let sample else { return }
        let renderer = view.pictures.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            // What comes next builds on a picture that is gone, unless it is a whole one.
            guard part.kind == .key else { return pictures.startAgain() }
        }
        renderer.enqueue(sample)
    }

    /// Opens the window, or turns it when the phone was turned.
    private func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let window = window ?? open()
        let room = (window.screen ?? .main)?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        // Keeps the longer side when the phone is turned.
        let longest = self.window == nil ? 760 : max(view.frame.width, view.frame.height)
        let scale = min(
            longest / max(size.width, size.height), room.width * 0.9 / size.width, room.height * 0.86 / size.height
        )
        let middle = CGPoint(x: window.frame.midX, y: window.frame.midY)
        window.contentAspectRatio = size
        window.setContentSize(CGSize(width: size.width * scale, height: size.height * scale))
        if self.window == nil {
            window.center()
            self.window = window
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } else {
            let frame = window.frame
            window.setFrameOrigin(CGPoint(x: middle.x - frame.width / 2, y: middle.y - frame.height / 2))
        }
    }

    private func open() -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 360, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.title = name() ?? "Phone"
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(width: 160, height: 160)
        window.contentView = view
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        clear()
        screen.close()
    }

    private func end() {
        // Already gone if the person has closed it.
        window?.close()
        clear()
    }

    private func clear() {
        pictures = ScreenPictures()
        view.pictures.sampleBufferRenderer.flush(removingDisplayedImage: true)
    }
}

private final class ScreenView: NSView {
    let pictures = AVSampleBufferDisplayLayer()

    init() {
        super.init(frame: .zero)
        pictures.videoGravity = .resizeAspect
        pictures.backgroundColor = .black
        layer = pictures
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Your phone's screen")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
