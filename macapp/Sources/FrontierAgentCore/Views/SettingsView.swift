import SwiftUI

/// Settings window: manage providers and models.
struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var selectedProviderID: UUID?
    @State private var editingProvider: ModelProvider?
    @State private var browserCheck = ""
    @State private var checkingBrowser = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                providerList
                    .frame(minWidth: 210, idealWidth: 240)
                providerDetail
                    .frame(minWidth: 380)
            }

            Divider()
            browserSettings
            Divider()
            footer
        }
        .frame(minWidth: 660, minHeight: 460)
        .onAppear {
            if selectedProviderID == nil {
                selectedProviderID = model.providers.first?.id
            }
        }
        .sheet(item: $editingProvider) { provider in
            providerSheet(provider)
        }
    }

    // MARK: - Provider List

    private var browserSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("联网研究优先使用 ego-browser", isOn: $model.browserPreferences.prefersEgo)
            Text("使用本机安装的 ego lite 浏览器查找资料、打开来源。更改从下次新建或恢复会话生效。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.browserPreferences.prefersEgo {
                HStack {
                    TextField("命令路径（留空自动查找）", text: $model.browserPreferences.executablePath)
                        .textFieldStyle(.roundedBorder)
                    Button(checkingBrowser ? "检测中…" : "检查安装") {
                        guard let root = model.location?.repositoryRoot else {
                            browserCheck = "请先选择 FA 运行环境。"
                            return
                        }
                        checkingBrowser = true
                        browserCheck = ""
                        Task {
                            browserCheck = await model.browserPreferences.check(repositoryRoot: root)
                            checkingBrowser = false
                        }
                    }
                    .disabled(checkingBrowser)
                }
                Text("遇到登录、验证码或浏览器接管时会等待你操作；未安装时会说明原因并使用其他检索工具。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !browserCheck.isEmpty {
                Text(browserCheck).font(.caption).textSelection(.enabled)
            }
        }
        .padding(12)
        .onChange(of: model.browserPreferences.executablePath) { _, _ in browserCheck = "" }
        .onChange(of: model.browserPreferences.prefersEgo) { _, _ in browserCheck = "" }
    }

    private var providerList: some View {
        VStack(spacing: 0) {
            List(model.providers, selection: $selectedProviderID) { provider in
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name)
                        .font(.system(size: 13))
                    if provider.isRepositoryDefault {
                        Text("从 .env 读取配置")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(provider.models.count) 个模型 · \(provider.wireProtocol.displayName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .tag(provider.id)
            }
            .listStyle(.sidebar)

            Divider()

            HStack {
                Button(action: addProvider) {
                    Label("添加供应商", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .help("配置一个完全自定义的 API 端点和初始模型")

                Spacer()
            }
            .padding(8)
            .background(.bar)
        }
    }

    // MARK: - Provider Detail

    @ViewBuilder
    private var providerDetail: some View {
        if let provider = model.providers.first(where: { $0.id == selectedProviderID }) {
            if provider.isRepositoryDefault {
                repositoryDefaultDetail
            } else {
                customProviderDetail(provider)
            }
        } else {
            Text("选择一个供应商")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var repositoryDefaultDetail: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Repository default (.env)")
                .font(.headline)
            Text("使用当前仓库 .env 中配置的模型。这是默认行为，与 CLI 完全一致。")
                .foregroundStyle(.secondary)
                .font(.callout)

            if let root = model.location?.repositoryRoot {
                Button("在 Finder 中打开 .env") {
                    NSWorkspace.shared.activateFileViewerSelecting([
                        root.appendingPathComponent(".env")
                    ])
                }
                .buttonStyle(.link)
            }

            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func customProviderDetail(_ provider: ModelProvider) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(provider.name)
                        .font(.headline)
                    Text(provider.baseURL)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("编辑") {
                    editingProvider = provider
                }
                Button("删除", role: .destructive) {
                    model.deleteProvider(provider.id)
                    selectedProviderID = model.providers.first?.id
                }
            }

            Divider()

            Text("模型")
                .font(.headline)

            if provider.models.isEmpty {
                Text("此供应商还没有配置模型")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(provider.models) { model in
                            modelRow(model)
                        }
                    }
                }
            }

            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func modelRow(_ model: ProviderModel) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.displayName)
                .font(.system(size: 13))
            HStack(spacing: 8) {
                Text(model.modelID)
                    .font(.system(size: 10, design: .monospaced))
                Text("·")
                Text("\(model.contextWindow) tokens")
                    .font(.caption)
                if let max = model.maxTokens {
                    Text("·")
                    Text("max \(max)")
                        .font(.caption)
                }
            }
            .foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Add / Edit

    private func addProvider() {
        let new = ModelProvider(
            name: "",
            baseURL: "",
            wireProtocol: .openai
        )
        editingProvider = new
    }

    private func providerSheet(_ provider: ModelProvider) -> some View {
        VStack(spacing: 0) {
            Text(provider.name.isEmpty ? "添加模型供应商" : "编辑供应商")
                .font(.headline)
                .padding(.top, 16)
                .padding(.horizontal, 20)

            ProviderEditor(
                provider: binding(for: provider),
                repositoryRoot: model.location?.repositoryRoot
            )
            .frame(width: 520, height: 440)

            Divider()

            HStack {
                if !provider.name.isEmpty && !provider.isRepositoryDefault {
                    Text("添加供应商前，请至少添加一个模型。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") {
                    editingProvider = nil
                }
                .keyboardShortcut(.cancelAction)
                Button(provider.models.isEmpty ? "添加" : "保存") {
                    model.addOrUpdateProvider(provider)
                    editingProvider = nil
                }
                .keyboardShortcut(.defaultAction)
                .disabled(provider.name.isEmpty || provider.baseURL.isEmpty || provider.models.isEmpty)
            }
            .padding(12)
            .background(.bar)
        }
        .frame(width: 560, height: 560)
    }

    private func binding(for provider: ModelProvider) -> Binding<ModelProvider> {
        Binding(
            get: { editingProvider ?? provider },
            set: { editingProvider = $0 }
        )
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Spacer()
            Button("完成") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(12)
        .background(.bar)
    }
}
