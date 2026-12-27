import AppKit
import AppModel
import Core
import os

/// Moves the pointer and types, as a mouse and a keyboard would. macOS allows it under Accessibility.
final class MacPointer: MacInput {
    private let wheel = MacWheel()
    private let logger = Logger(subsystem: "Bringback", category: "control")
    private var spaceChanges = 0
    private var isHeld = false
    private var clicks = 0
    private var lastClick = (time: Date.distantPast, place: CGPoint.zero)

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceChanges += 1 }
        }
    }

    func isAllowed(asks: Bool) -> Bool {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 does not let us use.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": asks] as CFDictionary)
    }

    func perform(_ input: ControlInput) {
        switch input {
        case .move(let across, let down):
            let now = place
            go(to: CGPoint(x: now.x + across, y: now.y + down))
        case .place(let across, let down):
            let screen = CGDisplayBounds(CGMainDisplayID())
            go(to: CGPoint(x: screen.minX + across * screen.width, y: screen.minY + down * screen.height))
        case .scroll(let across, let down): wheel.roll(across: across, down: down)
        case .click:
            count()
            mouse(.leftMouseDown)
            mouse(.leftMouseUp)
        case .rightClick:
            clicks = 1
            mouse(.rightMouseDown, .right)
            mouse(.rightMouseUp, .right)
        case .press:
            guard !isHeld else { return }
            count()
            isHeld = true
            mouse(.leftMouseDown)
        case .release:
            guard isHeld else { return }
            isHeld = false
            mouse(.leftMouseUp)
        case .text(let text): type(text)
        case .key(let key): press(key.code)
        case .gesture(let gesture): perform(gesture)
        }
    }

    private var place: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private func go(to wanted: CGPoint) {
        mouse(isHeld ? .leftMouseDragged : .mouseMoved, at: Self.inside(wanted, from: place))
    }

    /// The pointer cannot leave the displays, and there may be gaps between them.
    private static func inside(_ wanted: CGPoint, from now: CGPoint) -> CGPoint {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        let screens = ids.prefix(Int(count)).map(CGDisplayBounds)
        if screens.contains(where: { $0.contains(wanted) }) { return wanted }
        guard let screen = screens.first(where: { $0.contains(now) }) ?? screens.first else { return now }
        return CGPoint(
            x: min(max(wanted.x, screen.minX), screen.maxX - 1), y: min(max(wanted.y, screen.minY), screen.maxY - 1)
        )
    }

    /// Two quick ones at the same place are a double click. macOS leaves the counting to the mouse.
    private func count() {
        let now = place
        let isNear = hypot(now.x - lastClick.place.x, now.y - lastClick.place.y) < 6
        let isQuick = Date.now.timeIntervalSince(lastClick.time) < NSEvent.doubleClickInterval
        clicks = isNear && isQuick ? clicks + 1 : 1
        lastClick = (.now, now)
    }

    private func mouse(_ type: CGEventType, _ button: CGMouseButton = .left, at place: CGPoint? = nil) {
        let event = CGEvent(
            mouseEventSource: nil, mouseType: type, mouseCursorPosition: place ?? self.place, mouseButton: button
        )
        if type != .mouseMoved { event?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks)) }
        event?.post(tap: .cghidEventTap)
    }

    /// Works for every script and emoji, whatever keyboard this Mac has.
    private func type(_ text: String) {
        for letter in text {
            let units = Array(String(letter).utf16)
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: isDown)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                // Keys that are held on the Mac's own keyboard have nothing to do with it.
                event?.flags = []
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    private func perform(_ gesture: ControlInput.Gesture) {
        switch gesture {
        case .missionControl: MissionControl.open(.allWindows)
        case .appWindows: MissionControl.open(.appWindows)
        case .showDesktop: MissionControl.open(.desktop)
        case .apps: MissionControl.open(.apps)
        // macOS has no other way for these than the keys of its own shortcuts. Arrows count as function keys.
        case .nextSpace: changeSpace(.right)
        case .previousSpace: changeSpace(.left)
        case .zoomIn: press(24, with: .maskCommand)
        case .zoomOut: press(27, with: .maskCommand)
        }
    }

    private func changeSpace(_ key: ControlInput.Key) {
        let before = spaceChanges
        press(key.code, with: [.maskControl, .maskSecondaryFn])
        Task {
            try? await Task.sleep(for: .seconds(1))
            // Usually there is just no other desktop on that side.
            logger.info("A swipe to another desktop \(self.spaceChanges == before ? "changed nothing" : "worked")")
        }
    }

    private func press(_ code: CGKeyCode, with flags: CGEventFlags = []) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }
}

private extension ControlInput.Key {
    /// Where these are on every Mac keyboard.
    var code: CGKeyCode {
        switch self {
        case .return: 36
        case .tab: 48
        case .delete: 51
        case .escape: 53
        case .left: 123
        case .right: 124
        case .down: 125
        case .up: 126
        }
    }
}
