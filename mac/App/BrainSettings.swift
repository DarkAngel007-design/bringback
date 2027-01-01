import AppKit
import AppModel
import Core
import Security
import SwiftUI

/// The person's own keys for cloud models, in the Keychain. Only the one that is needed is ever read.
enum BrainKeys {
    private static func query(_ service: BrainChoice.Service) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Bringback AI",
         kSecAttrAccount as String: service.rawValue]
    }

    static func store(_ key: String, for service: BrainChoice.Service) throws {
        let data = [kSecValueData as String: Data(key.utf8)]
        let query = query(service)
        var status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            var item = query.merging(data) { _, value in value }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func key(_ service: BrainChoice.Service) throws -> String {
        var query = query(service)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8)
        else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return value
    }

    /// What the agent is started with. It does not start before the person has chosen.
    static func environment() throws -> [String: String] {
        guard let choice = BrainChoice.saved() else { throw CocoaError(.keyValueValidation) }
        var result = ["BRINGBACK_PROVIDER": choice.service.rawValue, "BRINGBACK_MODEL": choice.model]
        if let variable = choice.service.keyVariable { result[variable] = try key(choice.service) }
        return result
    }
}

struct BrainSettings: View {
    let reload: () async -> Void
    /// True when something cannot go on before the person has chosen.
    var isUrgent = false

    @State private var service = BrainChoice.saved()?.service
    @State private var model = BrainChoice.saved()?.model ?? ""
    @State private var key = ""
    @State private var status = ""
    @AppStorage("rememberApp") private var rememberApp = false
    @AppStorage("lastOpenedApp") private var lastApp = ""

    var body: some View {
        Form {
            Section {
                Picker("Model", selection: $service) {
                    if service == nil { Text("Choose…").tag(BrainChoice.Service?.none) }
                    ForEach(BrainChoice.Service.allCases) { Text($0.name).tag(BrainChoice.Service?.some($0)) }
                }
                .onChange(of: service) {
                    (key, status) = ("", "")
                    model = service.map { BrainChoice.savedModel(of: $0) } ?? ""
                }
                if let service {
                    TextField("Name of the model", text: $model)
                    if service != .local {
                        SecureField("Your API key", text: $key, prompt: Text("Empty keeps the saved one"))
                    }
                }
            } header: {
                Text("Who plans what you ask for?")
            } footer: {
                Text(explanation).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !isUrgent { memory }
            Section {} footer: {
                HStack {
                    Text(status).foregroundStyle(.secondary)
                    Spacer()
                    Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(!isComplete)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var memory: some View {
        Section {
            Toggle("Remember the last app I opened with \(AppInfo.name)", isOn: $rememberApp)
                .onChange(of: rememberApp) { if !rememberApp { AppMemory().forget() } }
            if rememberApp {
                HStack {
                    Text(lastApp.isEmpty ? "Say “Open Spotify”, then “Open it again”." : "Last app: \(lastApp)")
                    Spacer()
                    Button("Forget") { AppMemory().forget() }.disabled(lastApp.isEmpty)
                }
            }
        }
    }

    private var explanation: String {
        switch service {
        case nil:
            "A model on this Mac is free and private, and needs Ollama. One in the cloud is better at long requests. "
                + "It costs money, and its company receives what you ask."
        case .local?: "Free and private. It needs Ollama with this model on this Mac."
        case let service?:
            "\(service.name) receives the requests that need a model. For jobs with files, it also receives "
                + "what is in them. You pay \(service.name)."
        }
    }

    private var name: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isComplete: Bool { service != nil && !name.isEmpty }

    private func save() {
        guard let service, isComplete else { return }
        if service == .local, name.lowercased().hasSuffix("cloud") {
            status = "This one runs in the cloud. Choose one on this Mac."
            return
        }
        do {
            if service != .local {
                if key.isEmpty { _ = try BrainKeys.key(service) } else { try BrainKeys.store(key, for: service) }
            }
        } catch {
            status = key.isEmpty ? "Enter your API key." : "The key could not be saved in your Keychain."
            return
        }
        BrainChoice(service: service, model: name).save()
        key = ""
        Task {
            await reload()
            status = "Saved"
        }
    }
}

/// The same choice in a window of its own, when a request cannot go on without it.
@MainActor
final class BrainWindow {
    private var window: NSWindow?

    func show(reload: @escaping () async -> Void) {
        if window == nil {
            let new = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            new.title = "Choose a Model"
            new.isReleasedWhenClosed = false
            window = new
        }
        guard let window, !window.isVisible else { return bringForward() }
        window.contentView = NSHostingView(rootView: BrainSettings(reload: reload, isUrgent: true))
        window.center()
        bringForward()
    }

    func close() { window?.close() }

    private func bringForward() {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
