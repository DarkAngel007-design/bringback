import Foundation

/// The model that plans what the agent does. The person chooses it, and nothing is planned before that.
public struct BrainChoice: Equatable, Sendable {
    /// Where the model runs. The raw names are what the agent knows, and what is saved.
    public enum Service: String, CaseIterable, Identifiable, Sendable {
        case local, openai, openrouter, anthropic, google

        public var id: String { rawValue }

        public var name: String {
            switch self {
            case .local: "On this Mac"
            case .openai: "OpenAI"
            case .openrouter: "OpenRouter"
            case .anthropic: "Anthropic"
            case .google: "Google Gemini"
            }
        }

        /// Under this name, the agent finds the person's own key. A local model needs none.
        public var keyVariable: String? {
            self == .local ? nil : rawValue.uppercased() + "_API_KEY"
        }
    }

    public let service: Service
    public let model: String

    /// What the agent is built and tested with.
    public static let standard = BrainChoice(service: .local, model: "qwen3.5:9b")

    public init(service: Service, model: String) {
        self.service = service
        self.model = model
    }

    public var isCloud: Bool { service != .local }

    /// Stands under a plan that waits for a yes. `seen` is what the model gets to see.
    public func note(seen: String) -> String {
        isCloud ? "Planned by \(model). \(service.name) receives \(seen)." : "Planned on this Mac."
    }

    /// Nil until the person has chosen. There is no default, see decision 027.
    public static func saved(in defaults: UserDefaults = .standard) -> BrainChoice? {
        guard let service = defaults.string(forKey: chosen).flatMap(Service.init) else { return nil }
        let model = savedModel(of: service, in: defaults)
        return model.isEmpty ? nil : BrainChoice(service: service, model: model)
    }

    /// What was last used there, so that nobody types it twice.
    public static func savedModel(of service: Service, in defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: model + service.rawValue) ?? (service == .local ? standard.model : "")
    }

    public func save(in defaults: UserDefaults = .standard) {
        defaults.set(model, forKey: Self.model + service.rawValue)
        defaults.set(service.rawValue, forKey: Self.chosen)
    }

    private static let chosen = "brain.provider"
    private static let model = "brain.model."
}
