import Foundation

/// Reads the JSON of a message from another device.
///
/// Foundation's reader calls itself for each object inside another one. A message with hundreds of them, one in
/// the other, used up the memory for that and ended the whole app, also before anybody was paired. So this looks
/// at the depth first. Every message from outside has to come through here.
enum MessageText {
    /// The deepest real message, the menus of an app, has far fewer.
    static let deepest = 32

    /// Nil if it is no JSON object, or if it goes deeper than any message of ours.
    static func object(_ json: Data) -> [String: Any]? {
        guard isShallow(json) else { return nil }
        return (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
    }

    static func isShallow(_ json: Data) -> Bool {
        var depth = 0
        var isText = false
        var isEscaped = false
        for byte in json {
            // Foundation also reads UTF-16 and UTF-32, where this would count wrong. Both are full of zeros.
            if byte == 0 { return false }
            if isEscaped {
                isEscaped = false
                continue
            }
            switch byte {
            case UInt8(ascii: "\\") where isText: isEscaped = true
            case UInt8(ascii: "\""): isText.toggle()
            case UInt8(ascii: "{") where !isText, UInt8(ascii: "[") where !isText:
                depth += 1
                if depth > deepest { return false }
            case UInt8(ascii: "}") where !isText, UInt8(ascii: "]") where !isText: depth -= 1
            default: break
            }
        }
        return true
    }
}
