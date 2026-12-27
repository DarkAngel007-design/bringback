import AppKit
import ApplicationServices
import Core
import os

/// The open apps of this Mac and the menus of the one in front, for large buttons on the phone.
///
/// macOS shows the menus to whoever may move the pointer, so no other permission is needed. An actor, because
/// each question goes to another app, and a slow one must not hold up the pointer.
actor MacDesk {
    enum Failure: Error {
        /// The app has quit, or the menu has changed since the phone has seen it.
        case gone
    }

    private struct Front: Sendable {
        let id: pid_t
        let name: String
    }

    /// Deeper than this, nobody looks for anything on a phone.
    private static let deepest = 3
    private static let most = 1500
    private let logger = Logger(subsystem: "Bringback", category: "desk")

    func answer(_ message: DeskMessage) async throws -> DeskState? {
        switch message {
        case .apps:
            let (front, apps) = await Self.apps()
            return DeskState(app: front?.name ?? "", apps: apps)
        case .menus:
            guard let front = await Self.front() else { throw Failure.gone }
            var left = Self.most
            return DeskState(app: front.name, menus: menus(of: front.id, left: &left))
        case .open(let id):
            guard await Self.open(pid_t(id)) else { throw Failure.gone }
            return nil
        case .choose(let path, let title):
            guard let front = await Self.front() else { throw Failure.gone }
            try choose(path, title, in: front.id)
            return nil
        }
    }

    // MARK: Apps

    @MainActor private static func front() -> Front? {
        NSWorkspace.shared.frontmostApplication.map { Front(id: $0.processIdentifier, name: $0.localizedName ?? "") }
    }

    /// Those with a place in the Dock, with the one in front first and then by name.
    @MainActor private static func apps() -> (Front?, [DeskState.App]) {
        let front = front()
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { app in
            DeskState.App(
                id: Int(app.processIdentifier), name: app.localizedName ?? "?",
                front: app.processIdentifier == front?.id, icon: app.icon.flatMap(small)
            )
        }
        return (front, apps.sorted { one, two in
            one.front != two.front ? one.front : one.name.localizedCompare(two.name) == .orderedAscending
        })
    }

    /// Sharp on a phone, and only a few kilobytes.
    @MainActor private static func small(_ icon: NSImage) -> Data? {
        let side = 96
        guard let picture = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        icon.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        return picture.representation(using: .png, properties: [:])
    }

    /// As a click in the Dock, so its windows come back also if they were put away.
    @MainActor private static func open(_ id: pid_t) async -> Bool {
        guard let app = NSRunningApplication(processIdentifier: id), app.activationPolicy == .regular,
              let place = app.bundleURL
        else { return false }
        return (try? await NSWorkspace.shared.openApplication(at: place, configuration: .init())) != nil
    }

    // MARK: Menus

    private func menus(of app: pid_t, left: inout Int) -> [DeskState.Item] {
        guard let bar = menuBar(of: app) else { return [] }
        // The first one is the Apple menu. It is the same everywhere, and can shut down the Mac.
        return children(of: bar).enumerated().dropFirst().compactMap { index, menu in
            item(menu, at: [index], left: &left).flatMap { $0.items == nil ? nil : $0 }
        }
    }

    private func item(_ element: AXUIElement, at path: [Int], left: inout Int) -> DeskState.Item? {
        guard left > 0 else { return nil }
        left -= 1
        let names = [
            kAXTitleAttribute, kAXEnabledAttribute, kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute,
            kAXMenuItemMarkCharAttribute, kAXChildrenAttribute
        ]
        var found: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &found) == .success,
              let values = found as? [AnyObject], values.count == names.count,
              // A line between items has no title.
              let title = values[0] as? String, !title.isEmpty
        else { return nil }
        var items: [DeskState.Item]?
        // What an item opens is one element, and the items are in that.
        if path.count < Self.deepest, let menu = (values[5] as? [AXUIElement])?.first {
            items = children(of: menu).enumerated().compactMap { item($1, at: path + [$0], left: &left) }
        }
        let mark = values[4] as? String
        return DeskState.Item(
            title: title, path: path, enabled: values[1] as? Bool ?? true,
            keys: Self.keys(values[2] as? String, values[3] as? Int), checked: mark?.isEmpty == false ? true : nil,
            items: items
        )
    }

    /// As the menu shows it. The numbers are Apple's: ⌘ is there unless the fourth one says no.
    static func keys(_ letter: String?, _ modifiers: Int?) -> String? {
        guard let letter, !letter.isEmpty, letter.unicodeScalars.allSatisfy({ $0.value >= 32 }) else { return nil }
        let held = modifiers ?? 0
        return (held & 4 != 0 ? "⌃" : "") + (held & 2 != 0 ? "⌥" : "") + (held & 1 != 0 ? "⇧" : "")
            + (held & 8 == 0 ? "⌘" : "") + letter
    }

    /// Goes the same way again, and presses only what the person has seen there.
    private func choose(_ path: [Int], _ title: String, in app: pid_t) throws {
        guard var element = menuBar(of: app) else { throw Failure.gone }
        for (depth, index) in path.enumerated() {
            let parent = depth == 0 ? element : children(of: element).first
            guard let parent, case let items = children(of: parent), items.indices.contains(index)
            else { throw Failure.gone }
            element = items[index]
        }
        var found: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &found)
        guard found as? String == title else { throw Failure.gone }
        // It answers only once what it does is over, and that may be a question to the person.
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        guard result == .success || result == .cannotComplete else {
            logger.error("Could not choose something in a menu: \(result.rawValue)")
            throw Failure.gone
        }
    }

    private func menuBar(of app: pid_t) -> AXUIElement? {
        let element = AXUIElementCreateApplication(app)
        // Also for everything that is in it. An app that hangs must not make the phone wait.
        AXUIElementSetMessagingTimeout(element, 2)
        var found: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXMenuBarAttribute as CFString, &found) == .success, let found,
              CFGetTypeID(found) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeDowncast(found, to: AXUIElement.self)
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        var found: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &found)
        return found as? [AXUIElement] ?? []
    }
}

#if DEBUG
extension MacDesk {
    /// `Bringback -checkDesk <file>` writes down how much it finds and how long that takes, and nothing of what
    /// is in it. Only the app itself has the permission, so a test cannot do this.
    func check(writingTo file: URL) async {
        var lines: [String] = ["allowed: \(AXIsProcessTrusted())"]
        let clock = ContinuousClock()
        for message in [DeskMessage.apps, .menus] {
            var state: DeskState?
            let time = await clock.measure { state = try? await answer(message) }
            let all = state?.menus?.flatMap { $0.items ?? [] } ?? []
            lines.append(
                "\(message): \(time), apps \(state?.apps?.count ?? 0), menus \(state?.menus?.count ?? 0), items "
                    + "\(all.count), with keys \(all.filter { $0.keys != nil }.count), submenus "
                    + "\(all.filter { $0.items != nil }.count), bytes \((try? JSONEncoder().encode(state))?.count ?? 0)"
            )
        }
        try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
#endif
