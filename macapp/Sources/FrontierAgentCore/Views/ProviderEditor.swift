import SwiftUI

/// Add or edit a provider: name, base URL, API key, protocol, and its models.
struct ProviderEditor: View {
    @Binding var provider: ModelProvider
    /// Where to look for `.env` when the key field is left empty.
    let repositoryRoot: URL?
    @State private var editingModel: ProviderModel?
    @State private var fetchingModels = false
    @State private var fetchError: String?
    /// Probe results awaiting selection. Non-nil presents the picker; nothing is
    /// written to `provider.models` until the user confirms a choice there.
    @State private var discovered: [ProviderModel]?

    var body: some View {
        Form {
            Section {
                TextField("名称", text: $provider.name, prompt: Text("如：智谱 GLM"))
                TextField("Base URL", text: $provider.baseURL, prompt: Text("https://api.example.com/v1"))
                SecureField(
                    "API Key",
                    text: $provider.apiKey,
                    prompt: Text("留空则使用 .env 中的 key")
                )
                if provider.usesEnvironmentCredential {
                    Label(
                        "凭据来自仓库的 .env（权限 600）。填在这里会明文存进本 app "
                            + "的偏好设置（权限 644）。",
                        systemImage: "lock.shield"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Picker("API 格式", selection: $provider.wireProtocol) {
                    ForEach(APIProtocol.allCases) { proto in
                        Text(proto.displayName).tag(proto)
                    }
                }
            }

            Section("模型列表") {
                if provider.models.isEmpty {
                    HStack {
                        Image(systemName: "info.circle")
                        Text("当前没有配置模型，添加模型后可在聊天中使用。")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach($provider.models) { $model in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.displayName)
                                    .font(.system(size: 13))
                                Text(model.modelID)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("编辑") {
                                editingModel = model
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .onDelete { offsets in
                        provider.models.remove(atOffsets: offsets)
                    }
                }

                Button(action: addModel) {
                    Label("添加模型", systemImage: "plus")
                }
                .buttonStyle(.borderless)

                Button(action: fetchModels) {
                    Label(fetchingModels ? "获取中…" : "浏览可用模型…", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderless)
                .disabled(fetchingModels || provider.baseURL.isEmpty)
                .help("向端点查询模型列表，然后由你选择添加哪些")

                if let error = fetchError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        // Bind by id, not by index: the sheet's body re-evaluates after the
        // model is gone (deleted here, or replaced by a fetch), and an
        // index-based lookup traps at exactly that moment.
        .sheet(item: $editingModel, onDismiss: discardEmptyModels) { model in
            if let bound = binding(for: model) {
                ModelEditor(model: bound)
            } else {
                MissingModelNotice { editingModel = nil }
            }
        }
        .sheet(isPresented: .init(
            get: { discovered != nil },
            set: { if !$0 { discovered = nil } }
        )) {
            ModelPicker(
                discovered: discovered ?? [],
                alreadyConfigured: Set(provider.models.map(\.modelID)),
                onAdd: { chosen in provider.models.append(contentsOf: chosen) }
            )
        }
    }

    private func addModel() {
        let new = ProviderModel(modelID: "", displayName: "")
        provider.models.append(new)
        editingModel = new
    }

    /// Drops a row that was appended for editing but never given an id.
    ///
    /// `addModel` has to append before presenting so the editor has something to
    /// bind to; without this, cancelling out of "添加模型" leaves a blank row that
    /// would be saved to the provider.
    private func discardEmptyModels() {
        provider.models.removeAll {
            $0.modelID.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// A binding that tracks the model by id rather than by a captured index.
    ///
    /// Returns nil when the model is no longer in the list. A sheet's body can be
    /// re-evaluated after its item is removed, so a missing model is ordinary
    /// lifecycle, not a programmer error.
    private func binding(for model: ProviderModel) -> Binding<ProviderModel>? {
        guard provider.models.contains(where: { $0.id == model.id }) else { return nil }
        return Binding(
            get: {
                provider.models.first { $0.id == model.id } ?? model
            },
            set: { updated in
                guard let index = provider.models.firstIndex(where: { $0.id == model.id })
                else { return }
                provider.models[index] = updated
            }
        )
    }

    /// The key to authenticate the probe with, falling back to `.env`.
    ///
    /// Resolved per request and never assigned back to `provider.apiKey`, so a
    /// fetch does not quietly copy the secret into the app's preferences.
    private func probeKey() -> String {
        if !provider.apiKey.isEmpty { return provider.apiKey }
        guard let root = repositoryRoot else { return "" }
        return EnvCredential.value(of: EnvCredential.defaultName, repositoryRoot: root) ?? ""
    }

    private func fetchModels() {
        fetchingModels = true
        fetchError = nil
        let key = probeKey()

        Task {
            do {
                let fetched = try await ModelFetcher.fetchModels(
                    baseURL: provider.baseURL,
                    apiKey: key,
                    wireProtocol: provider.wireProtocol
                )
                await MainActor.run {
                    fetchingModels = false
                    guard !fetched.isEmpty else {
                        fetchError = "端点没有返回任何模型。"
                        return
                    }
                    // Hand off to the picker; the provider is untouched until the
                    // user confirms a selection there.
                    discovered = fetched.sorted { $0.modelID < $1.modelID }
                }
            } catch {
                await MainActor.run {
                    fetchError = error.localizedDescription
                    fetchingModels = false
                }
            }
        }
    }
}

/// Shown when the model behind an open sheet has disappeared.
///
/// Reachable by deleting a row while its editor is open. Previously this state
/// trapped; now it explains itself and closes.
struct MissingModelNotice: View {
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "questionmark.folder")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("这个模型已经不在列表里了")
                .font(.headline)
            Text("它可能在编辑器打开时被删除了。")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("好") { onDismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(28)
        .frame(width: 320)
    }
}

/// Edit a single model: model ID, display name, context window, max tokens.
struct ModelEditor: View {
    @Binding var model: ProviderModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("模型 ID", text: $model.modelID, prompt: Text("glm-4-plus"))
                TextField("显示名称", text: $model.displayName, prompt: Text("留空则使用模型 ID"))
                TextField("Context Window", value: $model.contextWindow, format: .number)
                TextField("Max Tokens (可选)", value: $model.maxTokens, format: .number)
                    .help("留空则使用运行时默认")
            }
            .formStyle(.grouped)
            .frame(width: 400)

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
            .background(.bar)
        }
        .frame(height: 280)
    }
}

/// Fetches the model list from a provider's `/v1/models` or Messages API.
public enum ModelFetcher {
    static func fetchModels(
        baseURL: String,
        apiKey: String,
        wireProtocol: APIProtocol
    ) async throws -> [ProviderModel] {
        guard let base = normalizedBase(baseURL) else {
            throw FetchError.invalidURL
        }

        let endpoint: URL
        switch wireProtocol {
        case .openai, .responses:
            endpoint = base.appendingPathComponent("models")
        case .anthropic:
            // Anthropic doesn't expose /models; return known models.
            return [
                ProviderModel(modelID: "claude-opus-4-20250514", displayName: "Claude Opus 4", contextWindow: 200_000),
                ProviderModel(modelID: "claude-sonnet-4-20250514", displayName: "Claude Sonnet 4", contextWindow: 200_000),
                ProviderModel(modelID: "claude-3-5-sonnet-20241022", displayName: "Claude 3.5 Sonnet", contextWindow: 200_000),
            ]
        }

        var request = URLRequest(url: endpoint, timeoutInterval: 10)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200...299: break
        case 401, 403: throw FetchError.unauthorized(status)
        case 404: throw FetchError.notFound
        default: throw FetchError.httpError(status)
        }

        let payload = try JSONDecoder().decode(ModelsResponse.self, from: data)
        return payload.data.map { raw in
            // No explicit context window: /v1/models does not report one, so
            // defer to ProviderModel's default rather than restating a number
            // here — the two drifted apart once already.
            ProviderModel(
                modelID: raw.id,
                displayName: raw.id
            )
        }
    }

    /// Cleans up a hand-typed base URL, or returns nil if it can't be trusted.
    ///
    /// `URL(string:)` accepts plenty that later yields a nonsense request: a bare
    /// host with no scheme, a stray space that percent-encodes into the path, or a
    /// full chat-completions path that would become `…/chat/completions/models`.
    /// Each of those produced a confusing wrong-looking model list rather than an
    /// error, so they are normalized or rejected up front.
    public static func normalizedBase(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Strip a trailing slash so appendingPathComponent can't double up.
        while text.hasSuffix("/") { text.removeLast() }

        // A user who pastes the full endpoint means the base that contains it.
        for suffix in ["/chat/completions", "/completions", "/messages", "/responses"]
        where text.hasSuffix(suffix) {
            text.removeLast(suffix.count)
            break
        }

        guard var parts = URLComponents(string: text) else { return nil }
        // No scheme means the host landed in `path`; assume https and re-parse.
        if parts.scheme == nil {
            guard let retry = URLComponents(string: "https://" + text) else { return nil }
            parts = retry
        }
        guard let scheme = parts.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty,
              !host.contains(" ")
        else { return nil }

        return parts.url
    }

    private struct ModelsResponse: Codable {
        let data: [ModelItem]
    }

    private struct ModelItem: Codable {
        let id: String
    }

    public enum FetchError: LocalizedError {
        case invalidURL
        case unauthorized(Int)
        case notFound
        case httpError(Int)

        /// Distinguishing these matters: "wrong key" and "wrong URL" have
        /// different fixes, and one message covering both sends people to check
        /// the field that was already correct.
        public var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "Base URL 格式错误 — 需要形如 https://api.example.com/v1"
            case .unauthorized(let code):
                return "HTTP \(code) — API Key 被拒绝（URL 本身是通的）"
            case .notFound:
                return "HTTP 404 — 这个端点没有 /models，请检查 Base URL"
            case .httpError(let code):
                return "HTTP \(code) — 端点返回了错误"
            }
        }
    }
}
