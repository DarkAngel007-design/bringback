#if DEBUG
import AppKit
import AVFoundation

/// `Bringback -checkLock <folder>` finds out what works while this Mac is locked, before anything is built on it.
/// It types a wrong password on purpose, so nobody has to give it the right one. If macOS counts it, typing works.
@MainActor
final class LockCheck {
    private let folder: URL
    private let camera = MacCamera()
    private var lines: [String] = []

    init(folder: URL) { self.folder = folder }

    func run(lock: () -> Void) async {
        write("typing allowed: \(AXIsProcessTrusted()), wrong passwords so far: \(count)")
        // It must refuse here, or a password could end up in a window.
        let refuses = await !LockScreen.type("x")
        write("types nothing while unlocked: \(refuses)")
        guard refuses, ask() else { return write("not started") }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            write("camera not allowed")
            return tell("The camera was not allowed", "Nothing was locked. You can start the test again.")
        }
        lock()
        await wait(3)
        guard LockScreen.isLocked else {
            write("did not lock")
            return tell("The Mac did not lock", "Nothing was typed.")
        }
        let screenOff = Process()
        screenOff.executableURL = URL(filePath: "/usr/bin/pmset")
        screenOff.arguments = ["displaysleepnow"]
        try? screenOff.run()
        await wait(6)
        let hasPhoto = await photo()
        let hasTyped = await typing()
        NSSound(named: "Glass")?.play()
        write("waiting for the person to unlock")
        while LockScreen.isLocked { await wait(1) }
        write("unlocked, wrong passwords: \(count)")
        tell("The test is done", """
        Photo while locked, with a dark screen: \(hasPhoto ? "works" : "not proven")
        Typing while locked, with a dark screen: \(hasTyped ? "works" : "not proven")
        """)
    }

    /// Counts only if the Mac was locked before and after it.
    private func photo() async -> Bool {
        let wasLocked = LockScreen.isLocked
        do {
            let photo = try await camera.photo()
            try photo.write(to: folder.appending(path: "locked.jpg"))
            write("photo of \(photo.count / 1024) KB, locked before \(wasLocked), after \(LockScreen.isLocked)")
            return wasLocked && LockScreen.isLocked
        } catch {
            write("no photo, \(error), locked before \(wasLocked)")
            return false
        }
    }

    /// One wrong password. True if macOS has counted it.
    private func typing() async -> Bool {
        let before = LockScreen.wrongPasswords
        let isTyped = await LockScreen.type("not my password")
        await wait(4)
        let after = LockScreen.wrongPasswords
        write("typed \(isTyped), counted \(before ?? -1) to \(after ?? -1), still locked \(LockScreen.isLocked)")
        guard let before, let after else { return false }
        return after > before
    }

    private var count: String { LockScreen.wrongPasswords.map(String.init) ?? "unknown" }

    private func ask() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Test the lock screen?"
        alert.informativeText = """
        Your Mac locks and its screen goes dark for about 20 seconds. Please touch nothing, not even the fingerprint \
        key, until you hear a sound. Then unlock it as always.

        Bringback types a wrong password once, on purpose, and takes one photo with the camera. It stays on this Mac.
        """
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }

    private func wait(_ seconds: Int) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func write(_ line: String) {
        lines.append("\(Date.now.formatted(date: .omitted, time: .standard)) \(line)")
        try? lines.joined(separator: "\n").write(
            to: folder.appending(path: "result.txt"), atomically: true, encoding: .utf8
        )
    }
}
#endif
