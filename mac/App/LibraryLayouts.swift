import AppModel
import Core
import SwiftUI

/// One row for each file, by day.
struct EntryList: View {
    let models: WindowModels

    var body: some View {
        @Bindable var library = models.library
        List(selection: $library.picked) {
            ForEach(library.days) { day in
                Section(day.id.dayName) {
                    ForEach(day.entries) { entry in
                        EntryRow(entry: entry).tag(entry.id).draggableFile(entry)
                            .contextMenu { EntryMenu(entry: entry, models: models) }
                    }
                }
            }
        }
        .overlay { if library.shown.isEmpty { NothingYet(library: library) } }
        .fileKeys(library)
    }
}

private struct EntryRow: View {
    let entry: HistoryEntry

    var body: some View {
        HStack(spacing: 10) {
            EntryPicture(entry: entry).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(entry.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(entry.time).font(.caption).foregroundStyle(.secondary)
                }
                Text(entry.direction).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// One large preview, and small pictures of the rest below it.
struct FilmstripView: View {
    let models: WindowModels

    var body: some View {
        let library = models.library
        VStack(spacing: 0) {
            EntryPreview(models: models)
            if !library.shown.isEmpty {
                Divider()
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 10) {
                            ForEach(library.shown) { entry in
                                Button { library.picked = entry.id } label: {
                                    EntryPicture(entry: entry, corner: 6).font(.title2).frame(width: 84, height: 62)
                                        .picked(library.picked == entry.id)
                                }
                                .buttonStyle(.plain).accessibilityLabel(entry.name).help(entry.name)
                                .draggableFile(entry)
                                .contextMenu { EntryMenu(entry: entry, models: models) }
                            }
                        }
                        .padding(14)
                    }
                    .frame(height: 90)
                    .onChange(of: library.picked) { withAnimation { scroller.scrollTo(library.picked) } }
                }
            }
        }
        .focusable().focusEffectDisabled().fileKeys(library, arrows: true)
    }
}

/// Pictures by day. A double click shows one large.
struct GalleryView: View {
    let models: WindowModels

    var body: some View {
        let library = models.library
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(library.days) { day in
                    Text(day.id.dayName).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 16)], spacing: 16) {
                        ForEach(day.entries) { tile($0) }
                    }
                }
            }
            .padding(20)
        }
        .overlay { if library.shown.isEmpty { NothingYet(library: library) } }
        .focusable().focusEffectDisabled().fileKeys(library, arrows: true)
    }

    private func tile(_ entry: HistoryEntry) -> some View {
        VStack(spacing: 5) {
            EntryPicture(entry: entry, corner: 8).font(.system(size: 32)).frame(height: 112)
                .picked(models.library.picked == entry.id)
            Text(entry.name).lineLimit(1).truncationMode(.middle)
            Text("\(entry.direction), \(entry.time)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(.rect)
        .onTapGesture(count: 2) {
            models.library.picked = entry.id
            models.library.look()
        }
        .simultaneousGesture(TapGesture().onEnded { models.library.picked = entry.id })
        .draggableFile(entry)
        .contextMenu { EntryMenu(entry: entry, models: models) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(models.library.picked == entry.id ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { models.library.picked = entry.id }
    }
}

/// A table like the Finder's, with the preview next to it.
struct TableView: View {
    let models: WindowModels

    var body: some View {
        @Bindable var library = models.library
        HSplitView {
            Table(library.shown, selection: $library.picked) {
                TableColumn("Name") { entry in
                    HStack {
                        EntryPicture(entry: entry, corner: 3).font(.caption).frame(width: 20, height: 20)
                        Text(entry.name).lineLimit(1).truncationMode(.middle)
                    }
                    .draggableFile(entry)
                }
                .width(min: 150, ideal: 210)
                TableColumn("Direction") { Text($0.direction) }.width(min: 70, ideal: 90)
                TableColumn("Date") { Text("\($0.date.dayName), \($0.time)") }.width(min: 90, ideal: 160)
            }
            .contextMenu(forSelectionType: HistoryEntry.ID.self) { ids in
                if let entry = library.shown.first(where: { ids.contains($0.id) }) {
                    EntryMenu(entry: entry, models: models)
                }
            } primaryAction: { _ in library.look() }
            .overlay { if library.shown.isEmpty { NothingYet(library: library) } }
            .fileKeys(library)
            .frame(minWidth: 330)
            EntryPreview(models: models).frame(minWidth: 240, idealWidth: 330)
        }
    }
}
