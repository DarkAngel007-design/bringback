import AppKit
import AppModel
import Core

/// Only controls in the foreground window are eligible. Never replay a press on timeout.
@MainActor
enum SurfaceDriver {
    private struct Match {
        let window: AXUIElement
        let element: AXUIElement
        let fields: [String: String]
    }

    static func run(_ action: SurfaceControl) async throws -> String {
        guard AXIsProcessTrusted() else {
            throw HandsTrouble(.automationStopped("Allow Bringback in Privacy & Security → Accessibility."))
        }
        let deadline = ContinuousClock.now + .seconds(8)
        repeat {
            try Task.checkCancellation()
            if let match = try await locate(action) {
                try Task.checkCancellation()
                return try await perform(action, on: match)
            }
            try await Task.sleep(for: .milliseconds(250))
        } while ContinuousClock.now < deadline
        throw HandsTrouble(.automationStopped("Make \(action.target) active and check the label “\(action.label)”."))
    }

    private static func perform(_ action: SurfaceControl, on match: Match) async throws -> String {
        switch action.operation {
        case .focus: try set(match.element, kAXFocusedAttribute, kCFBooleanTrue)
        case .fill: try await fill(action, in: match)
        case .schedule: return try await schedule(action, in: match)
        case .press: try press(match.element)
        }
        return action.sentence
    }

    private static func fill(_ action: SurfaceControl, in match: Match) async throws {
        let element = match.element
        try set(element, kAXFocusedAttribute, kCFBooleanTrue)
        try await Task.sleep(for: .milliseconds(200))
        guard let current = try await locate(action), CFEqual(match.window, current.window),
              CFEqual(current.element, element) else {
            throw HandsTrouble(.automationStopped("The field changed while focusing. Check the form."))
        }
        try Task.checkCancellation()
        try set(element, kAXValueAttribute, action.value as CFString)
        try await Task.sleep(for: .milliseconds(500))
        guard read(element, kAXValueAttribute) as? String == action.value else {
            throw HandsTrouble(.automationStopped("Check the value in “\(action.label)” before continuing."))
        }
    }

    /// The only one that can reach another person, so the person is asked once more, right before it.
    private static func schedule(_ action: SurfaceControl, in match: Match) async throws -> String {
        guard action.verifies(match.fields, at: .now) else {
            throw HandsTrouble(.automationStopped("Verify the date and time in the scheduling dialog yourself."))
        }
        let owner = NSWorkspace.shared.frontmostApplication
        let alert = NSAlert()
        alert.messageText = "Schedule delivery in \(action.target)?"
        alert.informativeText = "Check the recipient, message and local delivery time \(action.value) in the draft. "
            + "This will press “\(action.label)”."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Schedule delivery")
        guard alert.runModal() == .alertSecondButtonReturn else { throw CancellationError() }
        if NSWorkspace.shared.frontmostApplication == .current {
            owner?.activate()
            try await Task.sleep(for: .milliseconds(300))
        }
        guard let current = try await locate(action), CFEqual(match.window, current.window),
              CFEqual(match.element, current.element), action.verifies(current.fields, at: .now)
        else { throw HandsTrouble(.automationStopped("The scheduling window changed. Review the draft.")) }
        try Task.checkCancellation()
        try press(match.element)
        return "Scheduling requested. Check Scheduled in \(action.target)."
    }

    private static func press(_ element: AXUIElement) throws {
        guard AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else {
            throw HandsTrouble(.automationStopped("Check the last action in the app before retrying."))
        }
    }

    private static func set(_ element: AXUIElement, _ key: String, _ value: CFTypeRef) throws {
        guard AXUIElementSetAttributeValue(element, key as CFString, value) == .success else {
            throw HandsTrouble(.automationStopped("This control does not allow editing. Continue in the app."))
        }
    }

    private static func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, key as CFString, &value)
        return value
    }

    /// A control that the person could use too, with everything it is called.
    private struct Control {
        let role: String
        let labels: [String]
        var isEditable: Bool { Self.editable.contains(role) }
        var isClickable: Bool { Self.clickable.contains(role) }

        static let editable = ["AXTextField", "AXTextArea", "AXComboBox"]
        static let clickable = ["AXButton", "AXLink", "AXMenuItem", "AXPopUpButton", "AXRadioButton", "AXTab"]
    }

    /// Nil if nothing fits yet. Throws if it is not clear what is meant, or if it is not for us to press.
    private static func locate(_ action: SurfaceControl) async throws -> Match? {
        guard let app = NSWorkspace.shared.frontmostApplication, let name = app.localizedName else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = window(of: root, for: action) else { return nil }
        var stack: [(AXUIElement, URL?)] = [(window, nil)]
        var found: AXUIElement?
        var fields: [String: String] = [:]
        var visited = 0
        while let (node, parent) = stack.popLast() {
            visited += 1
            try await takeABreath(after: visited)
            let role = read(node, kAXRoleAttribute) as? String ?? ""
            let page = role == "AXWebArea" ? read(node, kAXURLAttribute) as? URL : nil
            if role == "AXWebArea", !isWanted(page, by: action, in: name) { continue }
            let site = page ?? parent
            let children = read(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
            stack.append(contentsOf: children.map { ($0, site) })
            guard action.matches(app: name, site: site), let control = control(node, role) else { continue }
            if action.operation == .schedule, !note(node, control, in: &fields) { return nil }
            guard try fits(control, action) else { continue }
            guard found == nil else { throw HandsTrouble(.automationStopped("More than one control has that label.")) }
            found = node
        }
        guard let found, app.isActive, let current = read(root, kAXFocusedWindowAttribute),
              CFEqual(window, current) else { return nil }
        return Match(window: window, element: found, fields: fields)
    }

    private static func window(of root: AXUIElement, for action: SurfaceControl) -> AXUIElement? {
        AXUIElementSetMessagingTimeout(root, 0.4)
        if action.target.contains(".") {
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        guard let focused = read(root, kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeDowncast(focused, to: AXUIElement.self)
    }

    private static func takeABreath(after visited: Int) async throws {
        guard visited <= 3000 else { throw HandsTrouble(.automationStopped("Narrow the view to one form.")) }
        if visited.isMultiple(of: 40) {
            await Task.yield()
            try Task.checkCancellation()
        }
    }

    private static func isWanted(_ page: URL?, by action: SurfaceControl, in name: String) -> Bool {
        guard let url = page else { return false }
        return action.matches(app: name, site: url)
    }

    /// Nil for what nobody can use now, and for passwords.
    private static func control(_ node: AXUIElement, _ role: String) -> Control? {
        guard read(node, kAXEnabledAttribute) as? Bool != false,
              read(node, kAXSubroleAttribute) as? String != "AXSecureTextField",
              Control.editable.contains(role) || Control.clickable.contains(role)
        else { return nil }
        var labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute]
            .compactMap { read(node, $0) as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        if let title = read(node, kAXTitleUIElementAttribute), CFGetTypeID(title) == AXUIElementGetTypeID(),
           let text = read(unsafeDowncast(title, to: AXUIElement.self), kAXValueAttribute) as? String {
            labels.append(text.lowercased())
        }
        return Control(role: role, labels: labels)
    }

    /// Keeps the date and the time that a scheduling dialog shows. False if there are two of one kind.
    private static func note(_ node: AXUIElement, _ control: Control, in fields: inout [String: String]) -> Bool {
        guard control.isEditable, let value = read(node, kAXValueAttribute) as? String else { return true }
        for label in Set(control.labels) where ["date", "time"].contains(label) {
            guard fields[label] == nil else { return false }
            fields[label] = value
        }
        return true
    }

    private static func fits(_ control: Control, _ action: SurfaceControl) throws -> Bool {
        guard control.labels.contains(action.label.lowercased()) else { return false }
        switch action.operation {
        case .fill, .focus: return control.isEditable
        case .schedule: return control.role == "AXButton"
        case .press:
            guard control.isClickable else { return false }
            guard !control.labels.contains(where: { $0.contains(/^(send|send now|submit|delete|buy|pay|publish)$/) })
            else { throw HandsTrouble(.automationStopped("Finish this action yourself.")) }
            return !action.opensSchedule || ["AXMenuItem", "AXPopUpButton"].contains(control.role)
                || action.label.lowercased().hasSuffix("options")
        }
    }
}
