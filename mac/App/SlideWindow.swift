import AppKit
import AppModel
import Core
import QuickLookThumbnailing
import SwiftUI

/// Shows what the person is sliding over from the phone: it comes out from under the notch and
/// follows the finger. The window covers a large area, but every click goes through it.
@MainActor
final class SlideWindow {
    private let outgoing = OutgoingModel()
    private static let size = CGSize(width: 820, height: 520)
    private let window: NSPanel

    init(presence: PresenceModel) {
        window = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        // Just under the notch panel, so a file seems to go into it.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        let view = SlideView(presence: presence, outgoing: outgoing, notch: Self.notch(of: NotchController.homeScreen))
        window.contentView = NSHostingView(rootView: view)
        place()
        window.orderFrontRegardless()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    /// Files on their way to the phone: the notch reaches for them and pulls them in.
    /// Returns when that is done, or at once if the person has turned animations off.
    func swallow(_ files: [URL], on screen: NSScreen?) async {
        guard let first = files.first, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        place(on: screen)
        await outgoing.show(first, count: files.count)
        if outgoing.slide == nil { place() }
    }

    /// The real notch, or a drop in the middle of the edge.
    private static func notch(of screen: NSScreen?) -> CGSize {
        guard let screen, screen.safeAreaInsets.top > 0 else {
            return CGSize(width: 150, height: 4)
        }
        let sides = (screen.auxiliaryTopLeftArea?.width ?? 0) + (screen.auxiliaryTopRightArea?.width ?? 0)
        return CGSize(width: screen.frame.width - sides, height: screen.safeAreaInsets.top)
    }

    private func place(on screen: NSScreen? = nil) {
        guard let screen = screen ?? NotchController.homeScreen else { return }
        let origin = CGPoint(x: screen.frame.midX - Self.size.width / 2, y: screen.frame.maxY - Self.size.height)
        window.setFrame(CGRect(origin: origin, size: Self.size), display: true)
        (window.contentView as? NSHostingView<SlideView>)?.rootView.notch = Self.notch(of: screen)
    }
}

/// What was just dropped here for the phone, for the second that it can be seen.
@MainActor @Observable
final class OutgoingModel {
    private(set) var slide: PresenceModel.Slide?
    private var round = 0

    func show(_ file: URL, count: Int) async {
        round += 1
        let mine = round
        let picture = await Self.quickPreview(of: file)
        guard mine == round else { return }
        let drag = Drag(id: "drag_out_\(mine)", name: file.lastPathComponent, count: count, preview: picture)
        slide = PresenceModel.Slide(drag: drag, across: 0.42, out: 0.93)
        try? await Task.sleep(for: .milliseconds(420))
        guard mine == round else { return }
        slide = PresenceModel.Slide(drag: drag, across: 0.42, out: 1, isDropped: true)
        try? await Task.sleep(for: .seconds(1))
        if mine == round { slide = nil }
    }

    /// Nothing if it takes too long. A large file must not hold up the notch.
    private static func quickPreview(of file: URL) async -> Data? {
        let (answers, answer) = AsyncStream.makeStream(of: Data?.self)
        let making = Task { answer.yield(await preview(of: file)) }
        let waiting = Task {
            try? await Task.sleep(for: .milliseconds(400))
            answer.yield(nil)
        }
        defer {
            making.cancel()
            waiting.cancel()
        }
        for await first in answers { return first }
        return nil
    }

    private static func preview(of file: URL) async -> Data? {
        let size = CGSize(width: 240, height: 240)
        let request = QLThumbnailGenerator.Request(
            fileAt: file, size: size, scale: 2, representationTypes: .thumbnail
        )
        let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        return image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

struct SlideView: View {
    let presence: PresenceModel
    let outgoing: OutgoingModel
    /// The size of the real notch. A screen without one gets a drop from its edge.
    var notch = CGSize(width: 180, height: 32)

    /// The last one, kept while it leaves the screen.
    @State private var shown: PresenceModel.Slide?
    @State private var picture: NSImage?
    @State private var bursts: [Burst] = []
    @Environment(\.accessibilityReduceMotion) private var isStill

    static let side = 190.0

    var body: some View {
        let slide = presence.slide ?? outgoing.slide
        let isIn = slide != nil && slide?.isDropped == false
        let out = isIn ? slide?.out ?? 0 : 0
        let across = shown?.across ?? 0.5
        ZStack(alignment: .top) {
            Color.clear
            light(strength: out)
            Drop(out: out, across: across, notch: notch).fill(.black)
            ForEach(bursts) { BubblesView(burst: $0) }
            if let shown {
                card(shown, out: out, isIn: isIn)
            }
        }
        .animation(isStill ? nil : .interactiveSpring(response: 0.24, dampingFraction: 0.68), value: slide)
        .onChange(of: slide) { before, now in follow(before, now) }
        .task(id: isIn) {
            guard !isIn else { return }
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { shown = nil }
        }
        .accessibilityHidden(true)
    }

    private func follow(_ before: PresenceModel.Slide?, _ now: PresenceModel.Slide?) {
        guard let now else { return }
        if before?.drag != now.drag { picture = now.drag.preview.flatMap(Self.small) }
        shown = now
        guard !isStill else { return }
        // Far enough to let go, and then again when it goes in.
        if now.out >= 1, (before?.out ?? 0) < 1, !now.isDropped {
            burst(at: CGPoint(x: Self.shift(now.across), y: 170), count: 14)
        }
        if now.isDropped, before?.isDropped != true { burst(at: CGPoint(x: 0, y: notch.height), count: 26) }
    }

    private func burst(at place: CGPoint, count: Int) {
        let new = Burst(place: place, count: count)
        bursts.append(new)
        Task {
            try? await Task.sleep(for: .seconds(1.3))
            bursts.removeAll { $0.id == new.id }
        }
    }

    /// How far beside the notch the card is.
    nonisolated static func shift(_ across: Double) -> Double { (across - 0.5) * 420 }

    /// How far below the top edge its upper side is.
    nonisolated static func depth(_ out: Double) -> Double { -125 + out * 265 }

    /// Violet and pink, like in the app on the phone.
    private func light(strength: Double) -> some View {
        ZStack {
            glow(Color(red: 0.48, green: 0.17, blue: 1)).offset(x: -110)
            glow(Color(red: 1, green: 0.18, blue: 0.53)).offset(x: 110, y: 20)
        }
        .opacity(strength * 0.9)
        .offset(y: -260)
    }

    private func glow(_ color: Color) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 30, endRadius: 260))
            .frame(width: 520, height: 520)
    }

    private func card(_ slide: PresenceModel.Slide, out: Double, isIn: Bool) -> some View {
        VStack(spacing: 10) {
            Group {
                if let picture {
                    Image(nsImage: picture).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color(white: 0.16)
                        Image(systemName: "doc.fill").font(.system(size: 64)).foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(.rect(cornerRadius: 34))
            .overlay(.white, in: .rect(cornerRadius: 34).stroke(lineWidth: 5))
            .overlay(alignment: .topTrailing) {
                if slide.drag.count > 1 {
                    Text("\(slide.drag.count)").font(.headline).foregroundStyle(.black)
                        .frame(minWidth: 34, minHeight: 34).background(.white, in: .capsule).offset(x: 10, y: -10)
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
            Text(slide.out >= 1 && isIn ? "Let go to drop" : slide.drag.name)
                .font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(.black.opacity(0.75), in: .capsule)
                .frame(maxWidth: 260)
                .opacity(isIn ? 1 : 0)
        }
        .rotationEffect(.degrees(isIn ? (slide.across - 0.5) * 26 : 0))
        // Sucked in: narrow first, like something going down a drain.
        .scaleEffect(
            x: isIn ? 0.55 + 0.5 * out : 0.12, y: isIn ? 0.7 + 0.35 * out : 0.5, anchor: .top
        )
        .offset(x: isIn ? Self.shift(slide.across) : 0, y: isIn ? Self.depth(out) : -Self.side * 0.9)
    }

    /// The picture comes from outside, so it is read by the system's own safe reader, and only small.
    private static func small(_ data: Data) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 480,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}

/// The notch turns liquid: it holds on to the card with a neck that gets thinner, until it lets go
/// and springs back.
struct Drop: Shape {
    var out: Double
    var across: Double
    let notch: CGSize

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(out, across) }
        set { (out, across) = (newValue.first, newValue.second) }
    }

    /// Where the neck breaks: just when the person may let go.
    private static let breaks = 0.985

    func path(in rect: CGRect) -> Path {
        guard out > 0.01 else { return Path() }
        let base = rect.minY + notch.height
        let left = CGPoint(x: rect.midX - notch.width / 2, y: base - 8)
        let right = CGPoint(x: rect.midX + notch.width / 2, y: base - 8)
        var path = Path()
        path.move(to: CGPoint(x: left.x, y: rect.minY))
        path.addLine(to: left)
        if out < Self.breaks {
            // Into the upper edge of the card, which lies on top.
            let tip = CGPoint(x: rect.midX + SlideView.shift(across), y: rect.minY + SlideView.depth(out) + 24)
            let long = max(0, tip.y - base)
            // The longer it gets, the thinner it is in the middle.
            let neck = max(7, notch.width * 0.42 * (1 - long / 135))
            let foot = min(notch.width * 0.46, 40 + neck * 0.6)
            let end = CGPoint(x: tip.x, y: max(base - 8, tip.y))
            let middle = CGPoint(x: (rect.midX + end.x) / 2, y: (base + end.y) / 2)
            path.addQuadCurve(
                to: CGPoint(x: middle.x - neck, y: middle.y), control: CGPoint(x: middle.x - neck, y: base)
            )
            path.addQuadCurve(
                to: CGPoint(x: end.x - foot, y: end.y), control: CGPoint(x: middle.x - neck, y: end.y - 4)
            )
            path.addLine(to: CGPoint(x: end.x + foot, y: end.y))
            path.addQuadCurve(
                to: CGPoint(x: middle.x + neck, y: middle.y), control: CGPoint(x: middle.x + neck, y: end.y - 4)
            )
            path.addQuadCurve(to: right, control: CGPoint(x: middle.x + neck, y: base))
        } else {
            // It has let go. A small drop still hangs from the notch.
            path.addCurve(
                to: right,
                control1: CGPoint(x: rect.midX - notch.width * 0.16, y: base + 26),
                control2: CGPoint(x: rect.midX + notch.width * 0.16, y: base + 26)
            )
        }
        path.addLine(to: CGPoint(x: right.x, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// Bubbles that fly apart and are gone.
struct Burst: Identifiable {
    struct Bubble {
        let way: CGVector
        let side: Double
        let color: Color
        let delay: Double
    }

    let id = UUID()
    let place: CGPoint
    let start = Date.now
    let bubbles: [Bubble]

    init(place: CGPoint, count: Int) {
        self.place = place
        let colors = [Color(red: 1, green: 0.48, blue: 0.72), Color(red: 0.81, green: 0.61, blue: 1), .white]
        bubbles = (0..<count).map { index in
            // Each one a good step further round, so they never fly in clumps.
            let turn = Double(index) * 2.4
            let far = Double.random(in: 60...190)
            return Bubble(
                way: CGVector(dx: cos(turn) * far, dy: abs(sin(turn)) * far * 0.9), side: .random(in: 6...26),
                color: colors[index % colors.count], delay: Double(index) * 0.008
            )
        }
    }
}

private struct BubblesView: View {
    let burst: Burst

    var body: some View {
        TimelineView(.animation) { time in
            Canvas { context, size in
                let now = time.date.timeIntervalSince(burst.start)
                for bubble in burst.bubbles {
                    let share = (now - bubble.delay) / 0.95
                    guard (0...1).contains(share) else { continue }
                    let far = 1 - pow(1 - share, 3)
                    let side = bubble.side * min(1, share * 5)
                    let middle = CGPoint(
                        x: size.width / 2 + burst.place.x + bubble.way.dx * far,
                        y: burst.place.y + bubble.way.dy * far
                    )
                    context.opacity = min(1, (1 - share) * 2)
                    let box = CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
                    context.fill(Path(ellipseIn: box), with: .color(bubble.color))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
