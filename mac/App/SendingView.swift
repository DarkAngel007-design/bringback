import AppModel
import SwiftUI

/// The files on their way, in the menu bar panel.
struct SendingView: View {
    let sending: SendModel

    var body: some View {
        if !sending.items.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("Sending").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(sending.items.prefix(6)) { item in
                    SendingRow(item: item) { sending.remove(item.id) }
                }
                if sending.items.count > 6 {
                    Text("and \(sending.items.count - 6) more").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct SendingRow: View {
    let item: SendModel.Item
    let remove: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.callout).lineLimit(1).truncationMode(.middle)
                status.font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if item.status == .sent {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
            } else {
                Button("Remove \(item.name)", systemImage: "xmark.circle.fill", action: remove)
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch item.status {
        case .waiting: Text("Waiting for your phone")
        case .preparing: Text("Getting ready")
        case .sending(let progress): ProgressView(value: progress).controlSize(.small)
        case .sent: Text("Sent")
        case .failed(let notice): Text("\(notice.title). \(notice.nextStep)").lineLimit(3)
        }
    }
}

/// The files that arrived most recently, in the menu bar panel.
struct ReceivedView: View {
    let files: [URL]

    var body: some View {
        if !files.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Received").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(files, id: \.self) { file in
                    HStack {
                        Text(file.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Button("Show \(file.lastPathComponent) in Finder", systemImage: "magnifyingglass") {
                            NSWorkspace.shared.activateFileViewerSelecting([file])
                        }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
