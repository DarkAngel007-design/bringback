import Core

/// "touch down 0.5 0.5" and the like, as the mouse over the mirrored phone would say it.
func touchInput(_ words: [String]) -> TouchInput? {
    let rest = Array(words.dropFirst(2))
    let numbers = rest.compactMap(Double.init)
    let place = numbers.count == 2 ? TouchInput.Place(across: numbers[0], down: numbers[1]) : nil
    return switch words.dropFirst().first {
    case "down": place.map(TouchInput.press)
    case "move": place.map(TouchInput.move)
    case "up": place.map(TouchInput.release)
    case "back": .back
    case "home": .home
    case "recents": .recents
    case "text": .text(rest.joined(separator: " "))
    case "key": rest.first.flatMap(TouchInput.Key.init).map(TouchInput.key)
    case "edit": rest.first.flatMap(TouchInput.Edit.init).map(TouchInput.edit)
    default: nil
    }
}
