import Testing
@testable import AppModel

/// The field of the lock screen, as macOS 27 behaves: the first key only makes it appear, and a wrong password
/// stays in it, selected.
private struct LockField {
    var text = ""
    var isShown = false
    var isSelected = false
    var ignoresShortcuts = false
    var sent: [String] = []

    mutating func press(_ keys: [LockKey]) { keys.forEach { press($0) } }

    private mutating func press(_ key: LockKey) {
        guard isShown else { return isShown = true }
        switch key {
        case .arrow: isSelected = false
        case .selectAll: if !ignoresShortcuts { isSelected = true }
        case .delete:
            if isSelected { text = "" } else { text = String(text.dropLast()) }
            isSelected = false
        case .letter(let letter):
            text = isSelected ? String(letter) : text + String(letter)
            isSelected = false
        case .enter:
            sent.append(text)
            isSelected = true
        }
    }
}

@Suite struct LockKeysTests {
    @Test func aWrongPasswordDoesNotStayInFrontOfTheNext() {
        var field = LockField()
        field.press(LockKey.keys(for: "wrong"))
        field.press(LockKey.keys(for: "right"))
        #expect(field.sent == ["wrong", "right"])
    }

    @Test func alsoIfTheLockScreenKnowsNoShortcuts() {
        var field = LockField(ignoresShortcuts: true)
        field.press(LockKey.keys(for: "wrong"))
        field.press(LockKey.keys(for: "right", leftBehind: 5))
        #expect(field.sent == ["wrong", "right"])
    }

    /// Somebody may have started to type at the Mac, and left.
    @Test func whatSomebodyLeftThereIsGoneToo() {
        var field = LockField(text: "half a pass", isShown: true)
        field.press(LockKey.keys(for: "right"))
        #expect(field.sent == ["right"])
    }
}
