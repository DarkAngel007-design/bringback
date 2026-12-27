import AppKit
import Core

/// With "desk many", there are as many apps and menu items as on a Mac in daily use, to see how it looks.
nonisolated(unsafe) var hasManyApps = false

/// Two apps and a menu, in place of what is really open on this Mac.
func pretendDesk(_ message: DeskMessage) throws -> DeskState? {
    if hasManyApps, let many = manyApps(message) { return many }
    struct Gone: Error {}
    let new = DeskState.Item(title: "New Note", path: [2, 0], enabled: true, keys: "⌘N")
    let copy = DeskState.Item(title: "Copy Link", path: [2, 1, 0], enabled: true)
    let share = DeskState.Item(title: "Share", path: [2, 1], enabled: false, items: [copy])
    let show = DeskState.Item(title: "Show Folders", path: [3, 0], enabled: true, keys: "⌃⌘S", checked: true)
    switch message {
    case .apps:
        return DeskState(app: "Notes", apps: [
            .init(id: 11, name: "Notes", front: true, icon: Data([1, 2, 3])),
            .init(id: 12, name: "Mail", front: false, icon: nil)
        ])
    case .menus:
        return DeskState(app: "Notes", menus: [
            .init(title: "File", path: [2], enabled: true, items: [new, share]),
            .init(title: "View", path: [3], enabled: true, items: [show])
        ])
    case .open(let app):
        guard [11, 12].contains(app) else { throw Gone() }
    case .choose(let path, let title):
        guard [new, copy, show].contains(where: { $0.path == path && $0.title == title }) else { throw Gone() }
    }
    return nil
}

/// Apps that every Mac has, with their real pictures.
private func manyApps(_ message: DeskMessage) -> DeskState? {
    let names = ["Safari", "Notes", "Mail", "Calendar", "Music", "Photos", "Maps", "Messages", "Reminders", "Preview"]
    switch message {
    case .apps:
        return DeskState(app: "Safari", apps: names.enumerated().map { index, name in
            let place = ["/System/Applications/\(name).app", "/Applications/\(name).app"]
                .first { FileManager.default.fileExists(atPath: $0) }
            return .init(id: index + 1, name: name, front: index == 0, icon: place.flatMap(picture))
        })
    case .menus:
        let rows: [(String, [(String, String?)])] = [
            ("Safari", [("About Safari", nil), ("Settings…", "⌘,"), ("Clear History…", nil), ("Quit Safari", "⌘Q")]),
            ("File", [
                ("New Window", "⌘N"), ("New Private Window", "⇧⌘N"), ("New Tab", "⌘T"), ("Open Location…", "⌘L"),
                ("Close Window", "⇧⌘W"), ("Save As…", "⌘S"), ("Share", nil), ("Export as PDF…", nil), ("Print…", "⌘P")
            ]),
            ("Edit", [("Undo", "⌘Z"), ("Copy", "⌘C")]), ("View", [("Reload Page", "⌘R")]),
            ("History", [("Back", "⌘[")]), ("Bookmarks", [("Add Bookmark…", "⌘D")]), ("Window", [("Zoom", nil)])
        ]
        return DeskState(app: "Safari", menus: rows.enumerated().map { menu, row in
            .init(title: row.0, path: [menu + 1], enabled: true, items: row.1.enumerated().map { index, item in
                let more = item.0 == "Share"
                    ? [DeskState.Item(title: "Send to Phone", path: [menu + 1, index, 0], enabled: true)] : nil
                return .init(
                    title: item.0, path: [menu + 1, index], enabled: item.0 != "Save As…", keys: item.1, items: more
                )
            })
        })
    default: return nil
    }
}

private func picture(_ place: String) -> Data? {
    let icon = NSWorkspace.shared.icon(forFile: place)
    guard let small = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 96, pixelsHigh: 96, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: small)
    icon.draw(in: CGRect(x: 0, y: 0, width: 96, height: 96))
    NSGraphicsContext.restoreGraphicsState()
    return small.representation(using: .png, properties: [:])
}
