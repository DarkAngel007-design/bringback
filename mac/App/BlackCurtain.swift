import AppKit
import AppModel
import SecondScreen

/// Black windows over every display, which the phone's picture leaves out. The displays themselves are darkened
/// as well, because no window can cover the pointer. macOS undoes both by itself if this app ends.
@MainActor
final class BlackCurtain: MacCurtain {
    private var covers: [NSWindow] = []
    private var monitors: [Any] = []
    private var changes: (any NSObjectProtocol)?
    private var darkening: Task<Void, Never>?
    private var hidesLockScreen = false
    /// A table that shakes also moves the mouse a little.
    private var moved = 0.0
    private var lastMove = Date.distantPast

    func draw(onTouch: @escaping @MainActor () -> Void) async -> Bool {
        lift()
        // Without this, nobody could be seen touching the keyboard.
        guard AXIsProcessTrusted(), await cover() else { return false }
        watch(onTouch)
        changes = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = Task { await self?.cover() } }
        }
        startDarkening()
        return true
    }

    /// Starts at once, also if it is waiting for its next time.
    private func startDarkening() {
        darkening?.cancel()
        darkening = Task { [weak self] in
            // macOS and other apps set it back now and then, and macOS also when a display wakes up.
            while !Task.isCancelled {
                self?.darken()
                try? await Task.sleep(for: .milliseconds(self?.hidesLockScreen == true ? 30 : 500))
            }
        }
    }

    func lift() {
        // Also in the middle of the typing, or nobody would light the display up again.
        let isDark = hidesLockScreen || !covers.isEmpty
        darkening?.cancel()
        darkening = nil
        hidesLockScreen = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let changes { NotificationCenter.default.removeObserver(changes) }
        changes = nil
        guard isDark else { return }
        CGDisplayRestoreColorSyncSettings()
        covers.forEach { $0.close() }
        covers = []
        Task { try? await PhoneScreen.leaveOut([]) }
    }

    func hideLockScreen(_ isHidden: Bool) {
        guard isHidden != hidesLockScreen else { return }
        hidesLockScreen = isHidden
        if isHidden || !covers.isEmpty { return startDarkening() }
        // Without the covers, the typing was all there was to hide.
        darkening?.cancel()
        darkening = nil
        CGDisplayRestoreColorSyncSettings()
    }

    /// The new covers are invisible until the phone's picture leaves them out, or it would turn black as well.
    private func cover() async -> Bool {
        let old = covers
        let new = NSScreen.screens.map(Self.window)
        covers = new
        do {
            try await leaveOut(old + new)
        } catch {
            new.forEach { $0.close() }
            covers = old
            try? await leaveOut(old)
            return false
        }
        // It may have been lifted meanwhile.
        guard covers.first === new.first, !new.isEmpty else {
            new.forEach { $0.close() }
            return false
        }
        new.forEach { $0.alphaValue = 1 }
        if !old.isEmpty {
            old.forEach { $0.close() }
            try? await leaveOut(new)
        }
        return true
    }

    private func leaveOut(_ windows: [NSWindow]) async throws {
        // While this Mac is locked, there is no picture, and macOS may not tell about windows.
        let isSure = !LockScreen.isLocked
        try await PhoneScreen.leaveOut(Set(windows.map { CGWindowID($0.windowNumber) }), isSure: isSure)
    }

    private static func window(for screen: NSScreen) -> NSWindow {
        let window = NSPanel(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.backgroundColor = .black
        window.alphaValue = 0
        window.hasShadow = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // What the phone clicks belongs to the apps below.
        window.ignoresMouseEvents = true
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        return window
    }

    private func darken() {
        // Whoever wants to unlock this Mac has to see the lock screen. Only while the phone types, it is hidden.
        guard hidesLockScreen || !LockScreen.isLocked else { return CGDisplayRestoreColorSyncSettings() }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        for id in ids.prefix(Int(count)) { CGSetDisplayTransferByFormula(id, 0, 0, 1, 0, 0, 1, 0, 0, 1) }
    }

    private func watch(_ onTouch: @escaping @MainActor () -> Void) {
        let all: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .scrollWheel, .keyDown,
            .flagsChanged, .swipe, .magnify
        ]
        let look: (NSEvent) -> Void = { [weak self] event in
            MainActor.assumeIsolated { if self?.isHand(event) == true { onTouch() } }
        }
        // One hears what goes to other apps, and the other what goes to this one.
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: all, handler: look),
            NSEvent.addLocalMonitorForEvents(matching: all) {
                look($0)
                return $0
            }
        ].compactMap { $0 }
    }

    /// What an app sends carries the number of its process, and what comes from a real device carries none.
    private func isHand(_ event: NSEvent) -> Bool {
        guard let source = event.cgEvent, source.getIntegerValueField(.eventSourceUnixProcessID) == 0 else {
            return false
        }
        guard event.type == .mouseMoved else { return true }
        if Date.now.timeIntervalSince(lastMove) > 1 { moved = 0 }
        lastMove = .now
        moved += abs(event.deltaX) + abs(event.deltaY)
        return moved > 6
    }
}
