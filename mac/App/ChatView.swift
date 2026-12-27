import AppModel
import Core
import SwiftUI

/// Everything that went back and forth with the phone, as one conversation.
struct ChatView: View {
    let models: WindowModels
    @State private var draft = ""

    /// Enough to scroll back through, and quick to draw.
    private var latest: [HistoryEntry] { models.library.entries.prefix(200).reversed() }

    var body: some View {
        if case .paired = models.pairing.screen {
            VStack(spacing: 0) {
                conversation
                composer
            }
        } else {
            VStack(spacing: 16) { PairingView(pairing: models.pairing, isHere: models.presence.isHere) }
                .frame(width: 280).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var conversation: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(latest.enumerated()), id: \.element.id) { index, entry in
                    if startsNewPart(index) {
                        Text("\(entry.date.dayName) \(entry.time)")
                            .font(.caption).foregroundStyle(.secondary).padding(4)
                    }
                    Bubble(entry: entry, models: models)
                }
                ForEach(models.sending.items.filter { $0.status != .sent }) { item in
                    OnItsWay(item: item, sending: models.sending)
                }
            }
            .padding(16)
        }
        .defaultScrollAnchor(.bottom)
        .overlay {
            if latest.isEmpty, models.sending.items.isEmpty {
                ContentUnavailableView(
                    "Say hello to your phone", systemImage: "bubble.left.and.bubble.right",
                    description: Text("What you type lands on your phone's clipboard. Files land in its Downloads.")
                )
            }
        }
    }

    /// The time is said again after a quarter of an hour.
    private func startsNewPart(_ index: Int) -> Bool {
        index == 0 || latest[index].date.timeIntervalSince(latest[index - 1].date) > 900
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Text or a link for your phone", text: $draft, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...6).onSubmit(send)
            Button("Send", systemImage: "arrow.up.circle.fill", action: send)
                .labelStyle(.iconOnly).buttonStyle(.borderless).font(.title2).foregroundStyle(.tint)
                .disabled(draft.isEmpty)
        }
        .padding(.leading, 14).padding(.trailing, 7).padding(.vertical, 7)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 17))
        .padding(14)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            // What did not arrive stays in the field, to try again.
            let hasArrived = await models.clip.send(text)
            if hasArrived, draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { draft = "" }
        }
    }
}

private struct Bubble: View {
    let entry: HistoryEntry
    let models: WindowModels

    private var isMine: Bool { entry.way == .sent }

    var body: some View {
        HStack {
            if isMine { Spacer(minLength: 50) }
            content.contextMenu { EntryMenu(entry: entry, models: models) }.draggableFile(entry)
            if !isMine { Spacer(minLength: 50) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.direction): \(entry.name)")
    }

    @ViewBuilder private var content: some View {
        switch entry.kind {
        case .text:
            Text(entry.text).textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundStyle(isMine ? .white : .primary)
                .background(isMine ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: shape)
        case .photo where entry.isThere:
            Button(action: open) { EntryPicture(entry: entry, corner: 16).frame(width: 240, height: 160) }
                .buttonStyle(.plain)
        case .photo, .file, .link:
            Button(action: open) {
                HStack(spacing: 10) {
                    EntryPicture(entry: entry, corner: 7).frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text(note).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 300, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                .padding(9).background(.quaternary, in: shape)
            }
            .buttonStyle(.plain)
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16) }

    private var note: String {
        if entry.kind == .link { return "Link" }
        return entry.isThere ? "File" : "Moved or deleted"
    }

    private func open() {
        if entry.kind == .link, let link = URL(string: entry.text) {
            NSWorkspace.shared.open(link)
        } else if let url = entry.url, entry.isThere {
            models.library.picked = entry.id
            models.library.looking = url
        }
    }
}

/// A file that is not on the phone yet.
private struct OnItsWay: View {
    let item: SendModel.Item
    let sending: SendModel

    var body: some View {
        HStack {
            Spacer(minLength: 50)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    status.font(.subheadline).foregroundStyle(.secondary)
                }
                Button("Remove \(item.name)", systemImage: "xmark.circle.fill") { sending.remove(item.id) }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 260).padding(11)
            .background(.quaternary, in: .rect(cornerRadius: 16))
        }
    }

    @ViewBuilder private var status: some View {
        switch item.status {
        case .waiting: Text("Goes as soon as your phone is back")
        case .preparing: Text("Getting ready")
        case .sending(let progress): ProgressView(value: progress).controlSize(.small)
        case .sent: Text("Sent")
        case .failed(let notice): Text("\(notice.title). \(notice.nextStep)")
        }
    }
}
