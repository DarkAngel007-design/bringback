import AppKit
import AppModel
import AVFoundation
import Core

/// Draws the phone's screen, and takes the mouse and the keyboard for it.
final class ScreenView: NSView {
    let pictures = AVSampleBufferDisplayLayer()
    var touch: (TouchInput) -> Void = { _ in }
    private lazy var pointer = MirrorPointer { [weak self] in self?.touch($0) }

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

    override var acceptsFirstResponder: Bool { true }
    /// A click that brings the window to the front is meant for the phone as well.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The window has the shape of the phone, so its whole content is the phone's screen.
    private func place(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x / max(bounds.width, 1), y: 1 - point.y / max(bounds.height, 1))
    }

    override func mouseDown(with event: NSEvent) { pointer.press(place(event)) }
    override func mouseDragged(with event: NSEvent) { pointer.drag(place(event)) }
    override func mouseUp(with event: NSEvent) { pointer.release(place(event)) }
    override func rightMouseDown(with event: NSEvent) { touch(.back) }

    override func scrollWheel(with event: NSEvent) {
        // What rolls on after the fingers have left. The phone does that by itself.
        guard event.momentumPhase.isEmpty else { return }
        let lines = event.hasPreciseScrollingDeltas ? 1 : 16.0
        let step = CGVector(
            dx: event.scrollingDeltaX * lines / max(bounds.width, 1),
            dy: event.scrollingDeltaY * lines / max(bounds.height, 1)
        )
        let phase: MirrorPointer.Phase = switch event.phase {
        case []: .wheel
        case .began: .began
        case .ended, .cancelled: .ended
        default: .moved
        }
        pointer.scroll(by: step, at: place(event), phase)
    }

    override func keyDown(with event: NSEvent) {
        if let input = Self.key(event) { return touch(input) }
        // The Mac's own shortcuts go on working.
        guard event.modifierFlags.isDisjoint(with: [.command, .control]), let text = event.characters,
              !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value >= 32 && !(0xF700...0xF8FF).contains($0.value) })
        else { return super.keyDown(with: event) }
        touch(.text(text))
    }

    /// Before the menu gets them, or ⌘C would copy on the Mac.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        else { return super.performKeyEquivalent(with: event) }
        let edit: TouchInput.Edit? = switch event.charactersIgnoringModifiers {
        case "c": .copy
        case "v": .paste
        case "x": .cut
        case "a": .selectAll
        default: nil
        }
        guard let edit else { return super.performKeyEquivalent(with: event) }
        touch(.edit(edit))
        return true
    }

    /// Where these are on every Mac keyboard.
    private static func key(_ event: NSEvent) -> TouchInput? {
        switch event.keyCode {
        case 36, 76: .key(.return)
        case 48: .key(.tab)
        case 51: .key(.delete)
        case 53: .back
        case 123: .key(.left)
        case 124: .key(.right)
        case 125: .key(.down)
        case 126: .key(.up)
        default: nil
        }
    }
}
