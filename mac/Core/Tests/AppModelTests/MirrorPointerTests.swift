import CoreGraphics
import Foundation
import Testing
@testable import AppModel
@testable import Core

@MainActor @Suite struct MirrorPointerTests {
    private final class Sent { var all: [TouchInput] = [] }
    private let sent = Sent()
    private let time = Locked(ContinuousClock.now)

    private func pointer(pause: Duration = .seconds(60)) -> MirrorPointer {
        MirrorPointer(pause: pause, now: { [time] in time.with { $0 } }, send: { [sent] in sent.all.append($0) })
    }

    private func later() { time.with { $0 += .milliseconds(20) } }

    @Test func aDragIsAFinger() {
        let pointer = pointer()
        pointer.drag(CGPoint(x: 0.1, y: 0.1))
        pointer.press(CGPoint(x: 0.5, y: 0.5))
        pointer.drag(CGPoint(x: 0.6, y: 0.5))
        // Too soon for one more, and the end says where it was.
        pointer.drag(CGPoint(x: 0.7, y: 0.5))
        later()
        pointer.drag(CGPoint(x: 0.8, y: 0.5))
        pointer.release(CGPoint(x: 1.4, y: 0.5))
        #expect(sent.all == [
            .press(.init(across: 0.5, down: 0.5)), .move(.init(across: 0.6, down: 0.5)),
            .move(.init(across: 0.8, down: 0.5)), .release(.init(across: 1, down: 0.5))
        ])
    }

    @Test func scrollingDragsAndLetsGo() {
        let pointer = pointer()
        pointer.scroll(by: CGVector(dx: 0, dy: -0.1), at: CGPoint(x: 0.5, y: 0.5), .began)
        later()
        pointer.scroll(by: CGVector(dx: 0, dy: -0.1), at: CGPoint(x: 0.5, y: 0.5), .moved)
        pointer.scroll(by: .zero, at: CGPoint(x: 0.5, y: 0.5), .ended)
        // Nothing holds on to the phone when the fingers rest first.
        pointer.scroll(by: .zero, at: CGPoint(x: 0.5, y: 0.5), .ended)
        #expect(sent.all.count == 4)
        #expect(sent.all.first == .press(.init(across: 0.5, down: 0.5)))
        guard case .release(let end) = sent.all.last else { Issue.record("the finger stays down"); return }
        #expect(abs(end.down - 0.3) < 0.001)
    }

    /// Otherwise resting two fingers on the trackpad could open something on the phone.
    @Test func aTinyScrollIsNotATap() {
        let pointer = pointer()
        for _ in 0..<3 {
            pointer.scroll(by: CGVector(dx: 0, dy: 0.005), at: CGPoint(x: 0.5, y: 0.5), .moved)
            later()
        }
        pointer.scroll(by: .zero, at: CGPoint(x: 0.5, y: 0.5), .ended)
        #expect(sent.all.isEmpty)
        // And it starts anew, so a few of them do not add up.
        for _ in 0..<3 { pointer.scroll(by: CGVector(dx: 0, dy: 0.005), at: CGPoint(x: 0.5, y: 0.5), .moved) }
        #expect(sent.all.isEmpty)
    }

    /// Next to the edge, one big step must not become a finger that comes and goes at the same place.
    @Test func noPressIsReleasedWhereItBegan() {
        let pointer = pointer()
        pointer.scroll(by: CGVector(dx: 0, dy: -3), at: CGPoint(x: 0.5, y: 0.1), .began)
        pointer.scroll(by: .zero, at: CGPoint(x: 0.5, y: 0.1), .ended)
        var down: TouchInput.Place?
        for input in sent.all {
            if case .press(let place) = input { down = place }
            if case .release(let place) = input { #expect(place != down) }
        }
        #expect(sent.all.count == 3)
    }

    @Test func aLongScrollStartsAgainAtTheEdge() {
        let pointer = pointer()
        for _ in 0..<12 {
            pointer.scroll(by: CGVector(dx: 0, dy: -0.1), at: CGPoint(x: 0.5, y: 0.6), .moved)
            later()
        }
        let presses = sent.all.filter { if case .press = $0 { true } else { false } }.count
        let releases = sent.all.filter { if case .release = $0 { true } else { false } }.count
        #expect(presses == 3 && releases == 2)
    }

    @Test func aWheelLetsGoByItself() async throws {
        let pointer = pointer(pause: .milliseconds(20))
        pointer.scroll(by: CGVector(dx: 0, dy: 0.1), at: CGPoint(x: 0.5, y: 0.5), .wheel)
        for _ in 0..<100 where sent.all.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(sent.all.last == .release(.init(across: 0.5, down: 0.6)))
    }

    @Test func thePhoneIsTouchedOnlyWhileItIsShown() async {
        let said = Locked<[String]>([])
        let live = LivePhone()
        let line = live.opened {} say: { text in said.with { $0.append(text) } }
        _ = live.received(.ready(port: 1), on: line, from: "10.0.0.2")
        let model = ScreenModel(live: live)
        model.touch(.back)
        #expect(said.with { $0.isEmpty })
    }
}
