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
                let element = match.element
                switch action.operation {
                case .focus:
                    try set(element, kAXFocusedAttribute, kCFBooleanTrue)
                case .fill:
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
                case .schedule:
                    guard action.verifies(match.fields, at: .now) else {
                        throw HandsTrouble(.automationStopped("Verify the date and time in the scheduling dialog yourself."))
                    }
                    let owner = NSWorkspace.shared.frontmostApplication
                    let alert = NSAlert()
                    alert.messageText = "Schedule delivery in \(action.target)?"
                    alert.informativeText = "Check the recipient, message and local delivery time \(action.value) in the draft. This will press “\(action.label)”."
                    alert.addButton(withTitle: "Cancel")
                    alert.addButton(withTitle: "Schedule delivery")
                    guard alert.runModal() == .alertSecondButtonReturn else { throw CancellationError() }
                    if NSWorkspace.shared.frontmostApplication == .current {
                        owner?.activate()
                        try await Task.sleep(for: .milliseconds(300))
                    }
                    guard let current = try await locate(action), CFEqual(match.window, current.window),
                          CFEqual(element, current.element), action.verifies(current.fields, at: .now)
                    else { throw HandsTrouble(.automationStopped("The scheduling window changed. Review the draft.")) }
                    try Task.checkCancellation()
                    try press(element)
                    return "Scheduling requested. Check Scheduled in \(action.target)."
                case .press:
                    try press(element)
                }
                return action.sentence
            }
            try await Task.sleep(for: .milliseconds(250))
        } while ContinuousClock.now < deadline
        throw HandsTrouble(.automationStopped("Make \(action.target) active and check the label “\(action.label)”."))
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

    private static func locate(_ action: SurfaceControl) async throws -> Match? {
        guard let app = NSWorkspace.shared.frontmostApplication, let name = app.localizedName else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.4)
        if action.target.contains(".") {
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        guard let focused = read(root, kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let window = unsafeDowncast(focused, to: AXUIElement.self)
        var stack: [(AXUIElement, URL?)] = [(window, nil)]
        var found: AXUIElement?
        var fields: [String: String] = [:]
        var visited = 0
        while let (node, parent) = stack.popLast() {
            visited += 1
            guard visited <= 3000 else { throw HandsTrouble(.automationStopped("Narrow the view to one form.")) }
            if visited.isMultiple(of: 40) {
                await Task.yield()
                try Task.checkCancellation()
            }
            let role = read(node, kAXRoleAttribute) as? String ?? ""
            var site = parent
            if role == "AXWebArea" {
                guard let url = read(node, kAXURLAttribute) as? URL, action.matches(app: name, site: url) else { continue }
                site = url
            }
            let children = read(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
            stack.append(contentsOf: children.map { ($0, site) })
            guard action.matches(app: name, site: site),
                  read(node, kAXEnabledAttribute) as? Bool != false,
                  read(node, kAXSubroleAttribute) as? String != "AXSecureTextField" else { continue }
            let editable = ["AXTextField", "AXTextArea", "AXComboBox"].contains(role)
            let clickable = ["AXButton", "AXLink", "AXMenuItem", "AXPopUpButton", "AXRadioButton", "AXTab"].contains(role)
            guard editable || clickable else { continue }
            var labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute]
                .compactMap { read(node, $0) as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            if let title = read(node, kAXTitleUIElementAttribute), CFGetTypeID(title) == AXUIElementGetTypeID(),
               let text = read(unsafeDowncast(title, to: AXUIElement.self), kAXValueAttribute) as? String {
                labels.append(text.lowercased())
            }
            if action.operation == .schedule, editable, let value = read(node, kAXValueAttribute) as? String {
                for label in Set(labels) where ["date", "time"].contains(label) {
                    guard fields[label] == nil else { return nil }
                    fields[label] = value
                }
            }
            guard labels.contains(action.label.lowercased()) else { continue }
            switch action.operation {
            case .fill, .focus: guard editable else { continue }
            case .press:
                guard clickable else { continue }
                guard !labels.contains(where: { $0.contains(/^(send|send now|submit|delete|buy|pay|publish)$/) })
                else { throw HandsTrouble(.automationStopped("Finish this action yourself.")) }
                if action.opensSchedule && !["AXMenuItem", "AXPopUpButton"].contains(role)
                    && !action.label.lowercased().hasSuffix("options") { continue }
            case .schedule: guard role == "AXButton" else { continue }
            }
            guard found == nil else { throw HandsTrouble(.automationStopped("More than one control has that label.")) }
            found = node
        }
        guard let found, app.isActive, let current = read(root, kAXFocusedWindowAttribute),
              CFEqual(window, current) else { return nil }
        return Match(window: window, element: found, fields: fields)
    }
}
