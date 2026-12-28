import CoreGraphics

/// The displays of this Mac, in an order that phone and Mac agree on.
public enum MacDisplays {
    /// The main one first, and then from left to right.
    public static var all: [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        let main = CGMainDisplayID()
        let others = ids.prefix(Int(count)).filter { $0 != main }.sorted {
            let (one, other) = (CGDisplayBounds($0), CGDisplayBounds($1))
            return (one.minX, one.minY) < (other.minX, other.minY)
        }
        return [main] + others
    }

    /// The main one if that display is not there any more.
    public static func id(_ number: Int) -> CGDirectDisplayID {
        let all = all
        return all.indices.contains(number) ? all[number] : CGMainDisplayID()
    }
}
