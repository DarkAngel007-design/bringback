import AppKit
import AppModel
import Core
import SwiftUI

/// Shows what the person is sliding over from the phone: it comes out from under the notch and
/// follows the finger. The window covers a large area, but every click goes through it.
@MainActor
final class SlideWindow {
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
        window.contentView = NSHostingView(rootView: SlideView(presence: presence))
        place()
        window.orderFrontRegardless()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    private func place() {
        guard let screen = NotchController.homeScreen else { return }
        let origin = CGPoint(x: screen.frame.midX - Self.size.width / 2, y: screen.frame.maxY - Self.size.height)
        window.setFrame(CGRect(origin: origin, size: Self.size), display: true)
    }
}

struct SlideView: View {
    let presence: PresenceModel

    /// The last one, kept while it leaves the screen.
    @State private var shown: PresenceModel.Slide?
    @State private var picture: NSImage?
    @Environment(\.accessibilityReduceMotion) private var isStill

    private static let side = 190.0

    var body: some View {
        let slide = presence.slide
        ZStack(alignment: .top) {
            Color.clear
            light(strength: slide.map { $0.isDropped ? 0 : $0.out } ?? 0)
            if let shown {
                card(shown, isLeaving: slide == nil)
            }
        }
        .animation(isStill ? nil : .interactiveSpring(response: 0.2, dampingFraction: 0.8), value: slide)
        .onChange(of: slide) { before, now in
            if let now {
                if before?.drag != now.drag { picture = now.drag.preview.flatMap(Self.small) }
                shown = now
            }
        }
        .task(id: slide == nil || slide?.isDropped == true) {
            guard slide == nil || slide?.isDropped == true else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { shown = nil }
        }
        .accessibilityHidden(true)
    }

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

    private func card(_ slide: PresenceModel.Slide, isLeaving: Bool) -> some View {
        let out = isLeaving || slide.isDropped ? 0 : slide.out
        return VStack(spacing: 10) {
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
            Text(slide.out >= 1 ? "Let go to drop" : slide.drag.name)
                .font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(.black.opacity(0.75), in: .capsule)
                .frame(maxWidth: 260)
        }
        .rotationEffect(.degrees((slide.across - 0.5) * 16))
        // Dropped, it shrinks into the notch, where the file then arrives.
        .scaleEffect(slide.isDropped ? 0.25 : 0.8 + 0.2 * out, anchor: .top)
        .opacity(slide.isDropped || isLeaving ? 0 : 1)
        .offset(
            x: slide.isDropped ? 0 : (slide.across - 0.5) * 420,
            y: -(Self.side + 70) + out * (Self.side + 150)
        )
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
