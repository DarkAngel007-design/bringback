import CoreGraphics
import Foundation
import Testing
@testable import AppModel

@MainActor @Suite struct NotchShareTests {
    private let suite = "notch-\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }
    private let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    private let panel = CGSize(width: 420, height: 200)

    private func neighbour(left: CGFloat, width: CGFloat, height: CGFloat = 33, level: Int = 26) -> NotchNeighbour {
        let frame = CGRect(x: left, y: screen.maxY - height, width: width, height: height)
        return NotchNeighbour(pid: 1, name: "Other", level: level, frame: frame)
    }

    @Test func aloneItStaysInTheMiddle() {
        let share = NotchShare(defaults: defaults)
        #expect(share.frame(for: panel, on: screen) == CGRect(x: 654, y: 917, width: 420, height: 200))
        #expect(share.level(usual: 25) == 25)
    }

    @Test func besideMeansThatNothingIsCovered() {
        let share = NotchShare(defaults: defaults)
        for other in [
            neighbour(left: 720, width: 287), neighbour(left: 300, width: 900),
            neighbour(left: 100, width: 1500, height: 300)
        ] {
            share.neighbour = other
            let frame = share.frame(for: panel, on: screen)
            #expect(!frame.intersects(other.frame), "\(other.frame) is covered by \(frame)")
            #expect(screen.contains(frame))
            #expect(share.level(usual: 25) == 25)
        }
    }

    @Test func itStaysInTheMiddleIfTheOtherIsSomewhereElse() {
        let share = NotchShare(defaults: defaults)
        share.neighbour = neighbour(left: 0, width: 200)
        #expect(share.frame(for: panel, on: screen).midX == screen.midX)
    }

    @Test func itWorksOnASecondScreenToo() {
        let share = NotchShare(defaults: defaults)
        let second = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        let other = CGRect(x: -1100, y: 1240, width: 280, height: 40)
        share.neighbour = NotchNeighbour(pid: 1, name: "Other", level: 26, frame: other)
        let frame = share.frame(for: panel, on: second)
        #expect(second.contains(frame) && !frame.intersects(other))
    }

    @Test func onTopIsJustAboveTheOther() {
        let share = NotchShare(defaults: defaults)
        share.choice = .onTop
        #expect(share.level(usual: 25) == 25)
        share.neighbour = neighbour(left: 720, width: 287, level: 26)
        #expect(share.level(usual: 25) == 27)
        #expect(share.frame(for: panel, on: screen).midX == screen.midX)
        share.neighbour = neighbour(left: 720, width: 287, level: 3)
        #expect(share.level(usual: 25) == 25)
    }

    @Test func theChoiceIsRemembered() {
        NotchShare(defaults: defaults).choice = .onTop
        #expect(NotchShare(defaults: defaults).choice == .onTop)
        defaults.set("nonsense", forKey: "notchChoice")
        #expect(NotchShare(defaults: defaults).choice == .beside)
        defaults.removePersistentDomain(forName: suite)
    }
}
