import AppModel
import Core
import QuickLook
import SwiftUI

/// Everything the app's window needs.
@MainActor
struct WindowModels {
    let library: LibraryModel
    let pairing: PairingModel
    let presence: PresenceModel
    let sending: SendModel
    let clip: ClipModel
    let jobs: JobModel
}

extension LibraryModel.Layout {
    var name: String {
        switch self {
        case .columns: "Columns"
        case .filmstrip: "Filmstrip"
        case .gallery: "Gallery"
        case .list: "List"
        case .sideBySide: "Side by Side"
        }
    }

    var symbol: String {
        switch self {
        case .columns: "rectangle.split.3x1"
        case .filmstrip: "squares.below.rectangle"
        case .gallery: "square.grid.2x2"
        case .list: "list.bullet"
        case .sideBySide: "rectangle.trailinghalf.inset.filled"
        }
    }
}

/// The app's window. It shows one column when it is narrow, and more the wider it gets.
struct LibraryWindow: View {
    /// Below this, there is room for one column only.
    private static let narrow = 620.0
    /// From here on, the sidebar fits as well.
    private static let roomy = 840.0

    let models: WindowModels
    @State private var width = 1_100.0
    @State private var isChoosing = false

    private var library: LibraryModel { models.library }

    var body: some View {
        @Bindable var library = library
        Group {
            if width < Self.narrow {
                NarrowView(models: models)
            } else {
                WideView(models: models, hasSidebar: width >= Self.roomy)
                    .searchable(text: $library.search, placement: .toolbar)
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .quickLookPreview($library.looking, in: library.files)
        .onChange(of: library.looking) { library.lookedAt(library.looking) }
        .dropDestination(for: URL.self) { urls, _ in send(urls) }
        .onPasteCommand(of: [.fileURL, .url, .utf8PlainText]) { _ in paste() }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { models.sending.add(urls) }
        }
        .toolbar { tools }
        // With a window, it is an app like any other, with a Dock icon and a menu bar.
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            if models.pairing.phone == nil, library.entries.isEmpty { library.place = .phone }
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        @Bindable var library = library
        if width >= Self.narrow {
            ToolbarItem {
                Picker("Layout", selection: $library.layout) {
                    ForEach(LibraryModel.Layout.allCases) { Label($0.name, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.menu).labelStyle(.iconOnly)
                .help("Change how files are shown")
            }
        }
        ToolbarItemGroup {
            Button("Send Clipboard", systemImage: "doc.on.clipboard") { Task { await models.clip.send() } }
                .help("Put what you copied on your phone's clipboard (\(SendShortcut.name))")
            Button("Send Files", systemImage: "plus") { isChoosing = true }
                .help("Choose files to send to your phone")
        }
    }

    /// Files go to the phone as files, and links as links.
    private func send(_ urls: [URL]) -> Bool {
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { models.sending.add(files) }
        for link in urls where !link.isFileURL {
            Task { await models.clip.send(link.absoluteString) }
        }
        return !urls.isEmpty
    }

    private func paste() {
        let files = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        if files.isEmpty {
            Task { await models.clip.send() }
        } else {
            models.sending.add(files)
        }
    }
}

/// One column: the files, or the conversation.
private struct NarrowView: View {
    private enum Part { case files, chat }

    let models: WindowModels
    @State private var part = Part.files

    var body: some View {
        VStack(spacing: 0) {
            if models.pairing.phone != nil {
                Picker("Show", selection: $part) {
                    Text("Files").tag(Part.files)
                    Text("Chat").tag(Part.chat)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .padding(.vertical, 8)
            }
            if part == .chat || models.pairing.phone == nil {
                ChatView(models: models)
            } else {
                dropHere
                EntryList(models: models)
            }
        }
        .navigationTitle(models.pairing.phone?.name ?? AppInfo.name)
        .navigationSubtitle(models.status)
    }

    private var dropHere: some View {
        VStack(spacing: 4) {
            Image(systemName: "arrow.down.doc").font(.title2.weight(.light)).accessibilityHidden(true)
            Text("Drop files, or press ⌘V")
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity).frame(height: 84)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
        .padding(.horizontal, 14).padding(.bottom, 4)
    }
}

/// Two or three columns, in the layout that the person likes.
private struct WideView: View {
    let models: WindowModels
    let hasSidebar: Bool
    @State private var columns = NavigationSplitViewVisibility.all

    private var library: LibraryModel { models.library }
    private var isChat: Bool { library.place == .phone }
    private var hasList: Bool { library.layout == .columns && !isChat }

    var body: some View {
        split
            .onChange(of: hasSidebar, initial: true) { arrange() }
            .onChange(of: hasList) { arrange() }
            .navigationTitle(title)
            .navigationSubtitle(isChat ? models.status : count)
    }

    @ViewBuilder private var split: some View {
        if hasList {
            NavigationSplitView(columnVisibility: $columns) {
                sidebar
            } content: {
                EntryList(models: models).navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 380)
            } detail: {
                EntryPreview(models: models).frame(minWidth: 280)
            }
        } else {
            NavigationSplitView(columnVisibility: $columns) {
                sidebar
            } detail: {
                if isChat { ChatView(models: models) } else { files }
            }
        }
    }

    @ViewBuilder private var files: some View {
        switch library.layout {
        case .columns: EmptyView()
        case .filmstrip: FilmstripView(models: models)
        case .gallery: GalleryView(models: models)
        case .list: TableView(models: models)
        case .sideBySide:
            HSplitView {
                FilmstripView(models: models).frame(minWidth: 320)
                ChatView(models: models).frame(minWidth: 260, idealWidth: 320, maxWidth: 420)
            }
        }
    }

    private var sidebar: some View {
        @Bindable var library = library
        return List(selection: $library.place) {
            Section("Shared") {
                Label("Recents", systemImage: "clock").tag(LibraryModel.Place.recents)
                Label("Photos", systemImage: "photo.on.rectangle").tag(LibraryModel.Place.photos)
                Label("Files", systemImage: "doc").tag(LibraryModel.Place.files)
                Label("Links", systemImage: "link").tag(LibraryModel.Place.links)
            }
            Section("Devices") {
                Label(models.pairing.phone?.name ?? "Pair a Phone", systemImage: "smartphone")
                    .tag(LibraryModel.Place.phone)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
    }

    private var count: String {
        let count = library.shown.count
        return count == 1 ? "1 item" : "\(count) items"
    }

    private var title: String {
        switch library.place {
        case .recents, nil: "Recents"
        case .photos: "Photos"
        case .files: "Files"
        case .links: "Links"
        case .phone: models.pairing.phone?.name ?? "Pair a Phone"
        }
    }

    private func arrange() {
        columns = hasSidebar ? .all : hasList ? .doubleColumn : .detailOnly
    }
}

extension WindowModels {
    var status: String {
        if pairing.phone == nil { return "No phone yet" }
        guard presence.isHere else { return "Not in reach" }
        return presence.battery.map { "Connected, battery \($0.now.level)%" } ?? "Connected"
    }
}

/// What the menu bar adds for the window.
struct LibraryCommands: Commands {
    let models: WindowModels

    var body: some Commands {
        SidebarCommands()
        CommandGroup(after: .toolbar) {
            ForEach(Array(LibraryModel.Layout.allCases.enumerated()), id: \.element) { index, layout in
                Toggle("as \(layout.name)", isOn: Binding {
                    models.library.layout == layout
                } set: { _ in
                    models.library.layout = layout
                    if models.library.place == .phone { models.library.place = .recents }
                })
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
            Button("Quick Look") { models.library.look() }.keyboardShortcut("y")
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Clear History…") { ClearHistory.ask(models.library) }.disabled(models.library.entries.isEmpty)
        }
    }
}

/// Asks once, because it cannot be undone.
@MainActor
private enum ClearHistory {
    static func ask(_ library: LibraryModel) {
        let alert = NSAlert()
        alert.messageText = "Clear the whole history?"
        alert.informativeText = "Your files stay where they are. This can't be undone."
        alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { library.clear() }
    }
}
