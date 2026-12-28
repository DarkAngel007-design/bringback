import CoreGraphics
import Foundation
import Observation

/// Another app that also has something at the notch. macOS gives a dropped file to whichever window is on top.
public struct NotchNeighbour: Equatable, Sendable {
    public let pid: Int32
    public let name: String
    /// Windows with a higher level are in front.
    public let level: Int
    /// Counted from the bottom left, as AppKit does.
    public let frame: CGRect

    public init(pid: Int32, name: String, level: Int, frame: CGRect) {
        self.pid = pid
        self.name = name
        self.level = level
        self.frame = frame
    }
}

/// What happens when another app uses the notch as well, while a file is dragged. The person chooses.
@MainActor @Observable
public final class NotchShare {
    public enum Choice: String, CaseIterable, Sendable {
        /// Both can be used, so nothing is taken away from the other app.
        case beside
        case onTop
    }

    public var choice: Choice {
        didSet { defaults.set(choice.rawValue, forKey: Self.key) }
    }

    /// Whoever else is at the notch right now.
    public var neighbour: NotchNeighbour?

    private static let key = "notchChoice"
    private static let gap: CGFloat = 8
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        choice = defaults.string(forKey: Self.key).flatMap(Choice.init) ?? .beside
    }

    /// Where the panel goes: at the top in the middle, or next to the other app if it is in the way.
    public func frame(for size: CGSize, on screen: CGRect) -> CGRect {
        var frame = CGRect(
            x: screen.midX - size.width / 2, y: screen.maxY - size.height, width: size.width, height: size.height
        )
        guard choice == .beside, let other = neighbour?.frame, frame.intersects(other) else { return frame }
        let left = other.minX - Self.gap - size.width
        let right = other.maxX + Self.gap
        if left >= screen.minX {
            frame.origin.x = left
        } else if right + size.width <= screen.maxX {
            frame.origin.x = right
        } else {
            frame.origin.y = max(screen.minY, other.minY - Self.gap - size.height)
        }
        return frame
    }

    /// Only as high as it has to be, so that the file under the pointer stays visible.
    public func level(usual: Int) -> Int {
        guard choice == .onTop, let neighbour else { return usual }
        return max(usual, neighbour.level + 1)
    }
}
