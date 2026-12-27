import AppKit
import AppModel
import AVFoundation
import Core
import SwiftUI

/// The window with the phone's screen. It opens with the first picture, and closing it stops the phone. The mouse
/// and the keyboard work in it as a finger and a keyboard do on the phone.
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
        view.touch = { [weak screen] in screen?.touch($0) }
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
            window.makeFirstResponder(view)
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
        window.addTitlebarAccessoryViewController(buttons())
        return window
    }

    /// What the lower edge of an Android phone has.
    private func buttons() -> NSTitlebarAccessoryViewController {
        let screen = screen
        let row = HStack(spacing: 2) {
            ForEach(PhoneButton.allCases, id: \.self) { button in
                Button { screen.touch(button.input) } label: { Image(systemName: button.symbol) }
                    .help(button.name)
                    .accessibilityLabel(button.name)
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = NSHostingView(rootView: row)
        accessory.view.frame.size = accessory.view.fittingSize
        accessory.layoutAttribute = .trailing
        return accessory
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

private enum PhoneButton: CaseIterable {
    case back, home, recents

    var input: TouchInput {
        switch self {
        case .back: .back
        case .home: .home
        case .recents: .recents
        }
    }

    var name: String {
        switch self {
        case .back: "Back"
        case .home: "Home"
        case .recents: "Recent Apps"
        }
    }

    var symbol: String {
        switch self {
        case .back: "chevron.backward"
        case .home: "circle"
        case .recents: "square.on.square"
        }
    }
}
