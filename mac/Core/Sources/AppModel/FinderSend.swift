import Foundation

/// A Finder service can arrive while the Keychain is still opening.
@MainActor
public final class FinderSend {
    private let sending: SendModel
    private var pending: [URL]? = []

    public init(sending: SendModel) {
        self.sending = sending
    }

    public func pairingLoaded() {
        guard let files = pending else { return }
        pending = nil
        if !files.isEmpty { sending.add(files) }
    }

    /// Reject the entire selection if any item isn't a local file.
    public func accept(_ files: [URL]) -> Bool {
        guard !files.isEmpty, files.allSatisfy({
            $0.isFileURL && ($0.host ?? "").isEmpty && $0.path.hasPrefix("/")
        }) else { return false }
        if pending != nil {
            pending?.append(contentsOf: files)
        } else {
            sending.add(files)
        }
        return true
    }
}
