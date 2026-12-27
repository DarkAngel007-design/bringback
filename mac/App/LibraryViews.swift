import AppModel
import AVKit
import Core
import PDFKit
import QuickLookThumbnailing
import SwiftUI

extension HistoryEntry {
    var symbol: String {
        switch kind {
        case .photo: "photo"
        case .file: "doc"
        case .link: "link"
        case .text: "text.quote"
        }
    }

    var direction: String { way == .sent ? "To phone" : "From phone" }
    var time: String { date.formatted(date: .omitted, time: .shortened) }
    var isThere: Bool { url.map { FileManager.default.fileExists(atPath: $0.path) } ?? (kind == .link) }

    /// The site is what a person looks for, and the rest only makes it long.
    var name: String { kind == .link ? text.replacing(/^https?:\/\/(www\.)?/.ignoresCase(), with: "") : text }
}

extension Date {
    /// Such as "Today" or "12 December".
    var dayName: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return "Today" }
        if calendar.isDateInYesterday(self) { return "Yesterday" }
        return formatted(.dateTime.day().month(.wide))
    }
}

/// A small picture of the file, or else what kind of thing it is.
struct EntryPicture: View {
    let entry: HistoryEntry
    var corner = 5.0
    @State private var picture: NSImage?

    var body: some View {
        ZStack {
            if let picture {
                Color.clear.overlay { Image(nsImage: picture).resizable().scaledToFill() }
            } else {
                Rectangle().fill(.quaternary.opacity(0.6))
                Image(systemName: entry.symbol).foregroundStyle(.secondary)
            }
        }
        .clipShape(.rect(cornerRadius: corner))
        .accessibilityHidden(true)
        .task(id: entry.id) {
            guard let url = entry.url else { return picture = nil }
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: 320, height: 320), scale: 2, representationTypes: .thumbnail
            )
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}

/// What a right click offers, in every layout.
struct EntryMenu: View {
    let entry: HistoryEntry
    let models: WindowModels

    var body: some View {
        if let url = entry.url {
            Button("Open") { NSWorkspace.shared.open(url) }.disabled(!entry.isThere)
            Button("Quick Look") {
                models.library.picked = entry.id
                models.library.look()
            }
            .disabled(!entry.isThere)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.disabled(!entry.isThere)
            Divider()
            Button("Send to Phone") { models.sending.add([url]) }.disabled(!entry.isThere)
            Button("Ask the Agent…") { models.jobs.drop([url]) }.disabled(!entry.isThere || models.jobs.isBusy)
        } else {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.text, forType: .string)
            }
            Button("Send to Phone") { Task { await models.clip.send(entry.text) } }
        }
        Divider()
        Button("Remove from History") { models.library.remove(entry.id) }
    }
}

extension View {
    /// The keys that work on files everywhere on the Mac.
    func fileKeys(_ library: LibraryModel, arrows: Bool = false) -> some View {
        onKeyPress(.space) {
            library.look()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            guard arrows else { return .ignored }
            library.move(-1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard arrows else { return .ignored }
            library.move(1)
            return .handled
        }
        .onDeleteCommand {
            if let picked = library.picked { library.remove(picked) }
        }
    }

    /// The file can be dragged into any other app.
    @ViewBuilder
    func draggableFile(_ entry: HistoryEntry) -> some View {
        if let url = entry.url, entry.isThere { draggable(url) } else { self }
    }

    /// The blue frame around what is selected.
    func picked(_ isPicked: Bool) -> some View {
        overlay {
            if isPicked {
                RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 3).padding(-3)
            }
        }
    }
}

/// Shown while there is nothing to show.
struct NothingYet: View {
    let library: LibraryModel

    var body: some View {
        if library.search.isEmpty {
            ContentUnavailableView(
                "Nothing here yet", systemImage: "tray",
                description: Text("Drop files here to send them to your phone. What comes back shows up here too.")
            )
        } else {
            ContentUnavailableView.search(text: library.search)
        }
    }
}

/// The selected file, large, without opening it.
struct EntryPreview: View {
    let models: WindowModels

    var body: some View {
        if let entry = models.library.pickedEntry {
            VStack(spacing: 14) {
                content(entry).frame(maxWidth: .infinity, maxHeight: .infinity)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        about(entry)
                        Spacer()
                        buttons(entry)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        about(entry)
                        buttons(entry)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(20)
        } else if models.library.shown.isEmpty {
            NothingYet(library: models.library)
        } else {
            ContentUnavailableView("Nothing selected", systemImage: "doc")
        }
    }

    @ViewBuilder
    private func content(_ entry: HistoryEntry) -> some View {
        if entry.kind == .link {
            ContentUnavailableView {
                Label(entry.name, systemImage: "link")
            } description: {
                Text(entry.text).textSelection(.enabled).lineLimit(3)
            }
        } else if let url = entry.url, entry.isThere {
            FileContent(url: url).id(url).draggableFile(entry)
        } else {
            ContentUnavailableView(
                "This file isn't there any more", systemImage: "questionmark.folder",
                description: Text("It was moved, renamed or deleted.")
            )
        }
    }

    private func about(_ entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.name).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
            Text("\(entry.direction) · \(entry.date.dayName), \(entry.time)").foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func buttons(_ entry: HistoryEntry) -> some View {
        HStack {
            if let url = entry.url {
                Button("Quick Look", systemImage: "eye") { models.library.look() }
                    .labelStyle(.iconOnly).help("Quick Look (Space)")
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Ask the Agent…") { models.jobs.drop([url]) }
                    .buttonStyle(.borderedProminent).disabled(models.jobs.isBusy)
            } else if let link = URL(string: entry.text) {
                Button("Open Link") { NSWorkspace.shared.open(link) }.buttonStyle(.borderedProminent)
            }
        }
        .fixedSize().disabled(!entry.isThere)
    }
}

/// Photos, papers and films show right here. For the rest, there is the picture that the Finder has.
private struct FileContent: View {
    let url: URL
    @State private var picture: NSImage?

    var body: some View {
        switch UTType(filenameExtension: url.pathExtension) {
        case let type? where type.conforms(to: .pdf):
            PaperView(url: url).clipShape(.rect(cornerRadius: 8))
        case let type? where type.conforms(to: .movie):
            FilmView(url: url).aspectRatio(16 / 9, contentMode: .fit).clipShape(.rect(cornerRadius: 8))
        default:
            Group {
                if let picture {
                    Image(nsImage: picture).resizable().scaledToFit().clipShape(.rect(cornerRadius: 8))
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable().scaledToFit().frame(width: 128)
                }
            }
            .task {
                // Made by another process, so a broken file cannot harm this app.
                let request = QLThumbnailGenerator.Request(
                    fileAt: url, size: CGSize(width: 1_400, height: 1_400), scale: 2, representationTypes: .thumbnail
                )
                picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            }
        }
    }
}

private struct PaperView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.backgroundColor = .clear
        view.document = PDFDocument(url: url)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}
}

private struct FilmView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player?.pause() }
}
