import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Files that just came from the phone: what they are, and what to do with them.
struct ArrivedView: View {
    let files: [URL]
    let phone: String?
    let isAgentBusy: Bool
    let ask: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Previews(files: files)
            VStack(alignment: .leading, spacing: 3) {
                Text(files.count == 1 ? files[0].lastPathComponent : "\(files.count) files")
                    .font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Text("From \(phone ?? "your phone")")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 6) {
                    Button("Ask the Agent", systemImage: "sparkles", action: ask)
                        .buttonStyle(.borderedProminent)
                        .disabled(isAgentBusy)
                        .help(isAgentBusy ? "The agent is busy with another job" : "Say what to do with this")
                    if files.count == 1 {
                        Button("Open") {
                            NSWorkspace.shared.open(files[0])
                            close()
                        }
                    }
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting(files)
                        close()
                    }
                    .labelStyle(.iconOnly).help("Show in Finder")
                }
                .controlSize(.small)
                // The panel never takes the keyboard here, and macOS would draw the main button in grey.
                .environment(\.controlActiveState, .key)
                .padding(.top, 5)
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly).buttonStyle(.plain)
                .font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                .help("Close")
        }
    }
}

/// Up to three pictures, one behind the other.
private struct Previews: View {
    let files: [URL]

    var body: some View {
        let shown = Array(files.suffix(3))
        ZStack {
            ForEach(Array(shown.enumerated()), id: \.element) { index, file in
                let depth = shown.count - 1 - index
                Preview(file: file)
                    .shadow(color: .black.opacity(0.6), radius: 3)
                    .scaleEffect(1 - 0.12 * Double(depth))
                    .offset(x: 9 * Double(depth), y: -7 * Double(depth))
            }
        }
        .frame(width: 64, height: 64)
        .padding(.trailing, files.count > 1 ? 9 : 0)
        .accessibilityHidden(true)
    }
}

/// What is in the file, as Finder would show it, and its icon until that is ready.
private struct Preview: View {
    let file: URL

    @Environment(\.displayScale) private var scale
    @State private var picture: NSImage?

    var body: some View {
        Group {
            if let picture {
                Image(nsImage: picture).resizable().scaledToFill()
                    .frame(width: 62, height: 62)
                    .clipShape(.rect(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.18)) }
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().scaledToFit()
                    .frame(width: 54, height: 54)
            }
        }
        .task(id: file) {
            let size = CGSize(width: 124, height: 124)
            let request = QLThumbnailGenerator.Request(
                fileAt: file, size: size, scale: scale, representationTypes: .thumbnail
            )
            // Without a picture, for example for a ZIP file, the icon says enough.
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}
