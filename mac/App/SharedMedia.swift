import AppKit
import AVFoundation
import Speech
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum SharedMedia {
    static func handle(_ url: URL, action: String) {
        guard ["open", "transcribe"].contains(action) else { return }
        let confirmation = NSAlert()
        confirmation.messageText = action == "open" ? "Open this shared file?" : "Transcribe this shared file?"
        confirmation.informativeText = url.lastPathComponent
        confirmation.addButton(withTitle: "Cancel")
        confirmation.addButton(withTitle: action == "open" ? "Open" : "Transcribe")
        guard confirmation.runModal() == .alertSecondButtonReturn else { return }
        let progress = action == "transcribe" ? MediaProgress(name: url.lastPathComponent) : nil
        let task = Task {
            defer { progress?.finish() }
            do {
                let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
                let sound = type?.conforms(to: .audio) == true || type?.conforms(to: .movie) == true
                if action == "open" {
                    let preview = type?.conforms(to: .image) == true || type?.conforms(to: .pdf) == true
                    guard sound || preview,
                          let viewer = NSWorkspace.shared.urlForApplication(withBundleIdentifier:
                            sound ? "com.apple.QuickTimePlayerX" : "com.apple.Preview")
                    else { throw Failure.unsupported }
                    try await NSWorkspace.shared.open([url], withApplicationAt: viewer, configuration: .init())
                } else {
                    guard sound, #available(macOS 26, *) else { throw Failure.unsupported }
                    let text = try await transcript(url)
                    try Task.checkCancellation()
                    guard !text.isEmpty else { throw Failure.noSpeech }
                    let result = try save(text, beside: url)
                    NSWorkspace.shared.activateFileViewerSelecting([result])
                }
            } catch {
                guard !Task.isCancelled else { return }
                let alert = NSAlert(error: error)
                alert.informativeText += "\nThe shared file is in your Bringback receive folder."
                alert.runModal()
            }
        }
        progress?.show { task.cancel() }
    }

    enum Failure: LocalizedError {
        case unsupported, noSpeech
        var errorDescription: String? {
            switch self {
            case .unsupported: "This media cannot be opened for the requested action."
            case .noSpeech: "No spoken words were recognized."
            }
        }
    }

    private static func save(_ text: String, beside url: URL) throws -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        for index in 1...1000 {
            let suffix = index == 1 ? "" : " (\(index))"
            let output = url.deletingLastPathComponent().appendingPathComponent("\(base) transcript\(suffix).txt")
            do {
                try Data(text.utf8).write(to: output, options: .withoutOverwriting)
                return output
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    @available(macOS 26, *)
    static func transcript(_ url: URL) async throws -> String {
        let asset = AVURLAsset(url: url)
        guard !(try await asset.loadTracks(withMediaType: .audio)).isEmpty,
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A),
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        else { throw Failure.unsupported }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try await export.export(to: temporary, as: .m4a)
        let module = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: []
        )
        try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
        let analyzer = SpeechAnalyzer(modules: [module])
        async let words = module.results.reduce(into: "") { $0 += String($1.text.characters) }
        try await analyzer.start(inputAudioFile: AVAudioFile(forReading: temporary), finishAfterFile: true)
        return try await words.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
private final class MediaProgress: NSObject, NSWindowDelegate {
    let name: String
    let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    var cancel: (() -> Void)?

    init(name: String) { self.name = name }

    func show(cancel: @escaping () -> Void) {
        self.cancel = cancel
        window.title = "Transcribing on this Mac"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: VStack(alignment: .leading, spacing: 12) {
            Text(name).lineLimit(2)
            ProgressView().progressViewStyle(.linear)
            Button("Cancel", action: { [weak self] in self?.window.close() })
        }.padding().frame(width: 320))
        window.center()
        window.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) { cancel?() }
    func finish() {
        cancel = nil
        window.close()
    }
}
