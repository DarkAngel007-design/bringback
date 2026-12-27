/// The keys that go to the lock screen, one after the other.
public enum LockKey: Equatable, Sendable {
    /// Types nothing. Since macOS 26 the field appears only with the first key, which is then lost.
    case arrow
    case selectAll, delete
    case letter(Character)
    case enter

    /// What to press for this password. macOS keeps a wrong one in the field, so that is emptied first: all at
    /// once, and then also letter by letter for the `leftBehind` letters of the last one, in case that did nothing.
    public static func keys(for password: String, leftBehind: Int = 0) -> [LockKey] {
        [.arrow, .selectAll, .delete] + Array(repeating: .delete, count: leftBehind)
            + password.map(LockKey.letter) + [.enter]
    }
}
