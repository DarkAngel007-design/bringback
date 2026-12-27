import AppModel
import SwiftUI

/// The switch for watching this Mac, in the panel.
struct GuardRow: View {
    let guarding: GuardModel

    var body: some View {
        HStack {
            Image(systemName: "eye").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Watch this Mac").font(.callout)
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("Watch this Mac", isOn: Binding { guarding.isOn } set: { isOn in
                Task { await guarding.turn(on: isOn) }
            })
            .toggleStyle(.switch).labelsHidden()
        }
        .controlSize(.small)
        .help("While this Mac is locked, it takes a photo when someone uses it, and sends it to your phone only.")
    }

    private var text: String {
        if guarding.waiting > 0 { return "\(guarding.waiting) photos wait for your phone" }
        return guarding.isOn ? "Awake, and ready once it is locked" : "Photos of whoever uses it while it's locked"
    }
}
