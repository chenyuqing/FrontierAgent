import Foundation

/// Wire protocol spoken by the endpoint.
public enum APIProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case openai = "chat_completions"
    case anthropic = "anthropic"
    case responses = "responses"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openai: return "OpenAI Chat Completions (/v1/chat/completions)"
        case .anthropic: return "Anthropic Messages (/v1/messages)"
        case .responses: return "Responses API"
        }
    }

    /// Compact form for chips and help text, where the full path is noise.
    public var shortName: String {
        switch self {
        case .openai: return "chat/completions"
        case .anthropic: return "anthropic/messages"
        case .responses: return "responses"
        }
    }

    /// Path appended to the base URL when probing for available models.
    ///
    /// Anthropic exposes `/v1/models` too, so the same discovery flow works for
    /// both; only the auth header differs.
    public var modelsPath: String { "/v1/models" }
}

/// A model belonging to a provider.
public struct ProviderModel: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var modelID: String
    public var displayName: String
    public var contextWindow: Int
    public var maxTokens: Int?

    public init(
        id: UUID = UUID(),
        modelID: String,
        displayName: String = "",
        // 256K, matching the runtime default in apodex/profiles/react.yaml
        // (OPENAI_CONTEXT_WINDOW:-262144). Keep the two in step: a smaller value
        // here would silently compact earlier than the runtime needs to.
        contextWindow: Int = 262_144,
        maxTokens: Int? = nil
    ) {
        self.id = id
        self.modelID = modelID
        self.displayName = displayName.isEmpty ? modelID : displayName
        self.contextWindow = contextWindow
        self.maxTokens = maxTokens
    }
}

/// A configured LLM provider with its API endpoint and models.
///
/// The app holds base URL, API key, and protocol directly — no `.env` indirection,
/// no `providers.yaml` registry. Switching = restart with `--resume` and inject
/// these into the child's environment.
public struct ModelProvider: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var baseURL: String
    public var apiKey: String
    public var wireProtocol: APIProtocol
    public var models: [ProviderModel]
    public var temperature: Double

    public init(
        id: UUID = UUID(),
        name: String,
        baseURL: String,
        apiKey: String = "",
        wireProtocol: APIProtocol,
        models: [ProviderModel] = [],
        temperature: Double = 1.0
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.wireProtocol = wireProtocol
        self.models = models
        self.temperature = temperature
    }

    /// The repository default: whatever `.env` currently selects.
    ///
    /// Always shown first. Base URL, key, and models are all resolved by the
    /// runtime from the checkout's own config, so the app never knows them.
    public static let repositoryDefault = ModelProvider(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
        name: "Repository default (.env)",
        baseURL: "",
        wireProtocol: .openai
    )

    public var isRepositoryDefault: Bool {
        id == Self.repositoryDefault.id
    }

    /// The runtime reads `OPENAI_BASE_URL` / `OPENAI_API_KEY` / `OPENAI_MODEL`
    /// from the environment. For Anthropic protocol, same variable names.
    ///
    /// Every field is omitted when empty rather than exported blank, which is what
    /// makes a partly-filled provider useful: an unset variable falls through to
    /// the checkout's own `.env`, while a blank one would shadow the real value
    /// with nothing and turn a half-filled form into an auth failure at the
    /// endpoint.
    ///
    /// Leaving `apiKey` empty is therefore the supported way to keep the
    /// credential in `.env` (mode `600`) instead of this app's preferences
    /// (mode `644`) — the endpoint and model can be overridden here without the
    /// app ever storing a secret.
    public func environmentOverlay(modelID: String) -> [String: String] {
        guard !isRepositoryDefault else { return [:] }
        var env: [String: String] = [:]
        if !baseURL.isEmpty { env["OPENAI_BASE_URL"] = baseURL }
        if !apiKey.isEmpty { env["OPENAI_API_KEY"] = apiKey }
        if !modelID.isEmpty { env["OPENAI_MODEL"] = modelID }
        env["OPENAI_PROTOCOL"] = wireProtocol.rawValue
        return env
    }

    /// Carry the selected model's limits as well as its endpoint. An omitted
    /// output limit keeps the runtime's configured default; preflight rejects
    /// limits that leave no room for input instead of sending an invalid request.
    public func environmentOverlay(model: ProviderModel) -> [String: String] {
        guard !isRepositoryDefault else { return [:] }
        var env = environmentOverlay(modelID: model.modelID)
        env["OPENAI_CONTEXT_WINDOW"] = String(model.contextWindow)
        if let maxTokens = model.maxTokens {
            env["OPENAI_MAX_TOKENS"] = String(maxTokens)
        }
        return env
    }

    /// True when this provider relies on `.env` for its credential.
    public var usesEnvironmentCredential: Bool {
        !isRepositoryDefault && apiKey.isEmpty
    }
}

/// Reads a single value out of the checkout's `.env`.
///
/// Used only to authenticate the "fetch available models" probe for a provider
/// whose key deliberately lives in `.env`. The value is returned to the caller
/// for one request and never stored, logged, or persisted — the app's own
/// preferences stay free of the secret, which is the entire point of leaving the
/// key field empty.
public enum EnvCredential {
    /// Return the value of `name` in `<repositoryRoot>/.env`, or nil.
    ///
    /// Understands `export ` prefixes, `#` comments, and single or double quoted
    /// values. An empty value reads as absent: a declared-but-blank key would
    /// otherwise send `Authorization: Bearer ` and fail confusingly.
    public static func value(of name: String, repositoryRoot: URL) -> String? {
        guard !name.isEmpty,
              let text = try? String(
                  contentsOf: repositoryRoot.appendingPathComponent(".env"),
                  encoding: .utf8
              )
        else { return nil }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if line.hasPrefix("export ") { line.removeFirst("export ".count) }

            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            guard key == name else { continue }

            var value = line[line.index(after: equals)...]
                .trimmingCharacters(in: .whitespaces)
            for quote in ["\"", "'"] where value.hasPrefix(quote) && value.hasSuffix(quote)
                && value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// The variable a provider's credential is conventionally stored under.
    public static let defaultName = "OPENAI_API_KEY"
}

/// A (provider, model) pair that can be selected in the composer.
public struct ModelProfile: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let providerID: UUID
    public let modelID: UUID

    public init(id: UUID = UUID(), providerID: UUID, modelID: UUID) {
        self.id = id
        self.providerID = providerID
        self.modelID = modelID
    }

    /// The repository default selection.
    public static let repositoryDefault = ModelProfile(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        providerID: ModelProvider.repositoryDefault.id,
        modelID: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    )

    public var isRepositoryDefault: Bool {
        providerID == ModelProvider.repositoryDefault.id
    }
}

/// Persists providers and the current selection.
public final class ModelProfileStore {
    private let defaults: UserDefaults
    private let providersKey = "models.providers"
    private let selectionKey = "models.selectedProfileID"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadProviders() -> [ModelProvider] {
        guard let data = defaults.data(forKey: providersKey),
              let stored = try? JSONDecoder().decode([ModelProvider].self, from: data)
        else {
            return [.repositoryDefault]
        }
        var providers = stored.filter { !$0.isRepositoryDefault }
        providers.insert(.repositoryDefault, at: 0)
        return providers
    }

    public func saveProviders(_ providers: [ModelProvider]) {
        let custom = providers.filter { !$0.isRepositoryDefault }
        guard let data = try? JSONEncoder().encode(custom) else { return }
        defaults.set(data, forKey: providersKey)
    }

    /// A `ProviderModel.id` — the same currency as `AppModel.selectedModelID`.
    ///
    /// The fallback is deliberately the default profile's *model* id, not the
    /// profile's own id. Both are UUIDs, so returning the wrong one type-checks
    /// and then silently fails to resolve against any provider's model list.
    public func loadSelection() -> UUID {
        guard let raw = defaults.string(forKey: selectionKey),
              let id = UUID(uuidString: raw)
        else {
            return ModelProfile.repositoryDefault.modelID
        }
        return id
    }

    public func saveSelection(_ id: UUID) {
        defaults.set(id.uuidString, forKey: selectionKey)
    }
}
