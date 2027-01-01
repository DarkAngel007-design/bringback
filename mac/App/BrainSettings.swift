import AppModel
import Security
import SwiftUI

enum BrainConfig {
    static let names = ["local", "openai", "openrouter", "anthropic", "google"]
    static let labels = ["Local only (Ollama)", "OpenAI", "OpenRouter", "Anthropic", "Google Gemini"]
    static let variables = ["openai": "OPENAI_API_KEY", "openrouter": "OPENROUTER_API_KEY",
                            "anthropic": "ANTHROPIC_API_KEY", "google": "GOOGLE_API_KEY"]
    static var provider: String { UserDefaults.standard.string(forKey: "brain.provider") ?? "local" }
    static func model(_ provider: String) -> String {
        UserDefaults.standard.string(forKey: "brain.model." + provider) ?? (provider == "local" ? "qwen3.5:9b" : "")
    }
    private static func query(_ provider: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Bringback AI",
         kSecAttrAccount as String: provider]
    }
    static func store(_ key: String, for provider: String) throws {
        let data = [kSecValueData as String: Data(key.utf8)]
        let query = query(provider)
        var status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            var item = query.merging(data) { _, value in value }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    static func key(_ provider: String) throws -> String {
        var query = query(provider)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8)
        else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return value
    }
    static func environment() throws -> [String: String] {
        let provider = Self.provider
        var result = ["BRINGBACK_PROVIDER": provider, "BRINGBACK_MODEL": model(provider)]
        if let variable = variables[provider] { result[variable] = try key(provider) }
        return result
    }
}

struct BrainSettings: View {
    let reload: () async -> Void
    @State private var provider = BrainConfig.provider
    @State private var model = BrainConfig.model(BrainConfig.provider)
    @State private var key = ""
    @AppStorage("rememberApp") private var rememberApp = false
    @AppStorage("lastOpenedApp") private var lastApp = ""
    @State private var status = ""

    var body: some View {
        Form {
            Toggle("Remember the last app I opened with Bringback", isOn: $rememberApp)
                .onChange(of: rememberApp) {
                    if !rememberApp { AppMemory().forget() }
                }
            if rememberApp {
                HStack {
                    Text(lastApp.isEmpty ? "Say “Open Spotify”, then “Open it again”." : "Last app · " + lastApp)
                    Spacer()
                    Button("Forget") { AppMemory().forget() }.disabled(lastApp.isEmpty)
                }
            }
            Picker("Planner", selection: $provider) {
                ForEach(Array(zip(BrainConfig.names, BrainConfig.labels)), id: \.0) { name, label in
                    Text(label).tag(name)
                }
            }.onChange(of: provider) {
                key = ""
                status = ""
                model = BrainConfig.model(provider)
            }
            TextField("Model ID", text: $model)
            if provider != "local" {
                SecureField("API key (blank keeps saved key)", text: $key)
                Text("Model requests and content used by AI jobs go to the selected provider.")
            }
            Button("Save") {
                do {
                    if provider == "local", model.lowercased().hasSuffix("cloud") {
                        status = "Choose an installed local Ollama model."
                        return
                    }
                    if provider != "local" {
                        if key.isEmpty {
                            _ = try BrainConfig.key(provider)
                        } else {
                            try BrainConfig.store(key, for: provider)
                        }
                    }
                    let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
                    UserDefaults.standard.set(name, forKey: "brain.model." + provider)
                    UserDefaults.standard.set(provider, forKey: "brain.provider")
                    key = ""
                    Task { await reload(); status = "Saved" }
                } catch { status = "Check the API key and unlock Keychain. " + error.localizedDescription }
            }.disabled(model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if !status.isEmpty { Text(status) }
        }.padding().frame(width: 440)
    }
}
