import SwiftUI
import FrontierCore

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ViewState<ModelGroup?> private var editing = nil
    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版本"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let buildLabel = build.map { " (\($0))" } ?? ""
        return "Frontier · \(version)\(buildLabel) · Native"
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("模型各司其职", systemImage: "square.stack.3d.up").font(.headline)
                    Text("为不同服务商添加独立模型组，对话与生图分别选择。也可以为同一服务商保存多组模型配置。").font(.subheadline).foregroundStyle(.secondary)
                }
                groups(.chat)
                groups(.image)
                FathomSettingsSection(model: model)
                Section {
                    Label(model.codexStatus, systemImage: "cpu").font(.callout)
                    Button("检查内置 Codex") { model.checkCodexRuntime() }
                        .disabled(model.connectionBusy).accessibilityIdentifier("checkCodexRuntime")
                    if !model.runtimeMeasurements.isEmpty {
                        DisclosureGroup("本次运行测量") {
                            ForEach(Array(model.runtimeMeasurements.enumerated()), id: \.offset) { _, value in Text(value).font(.caption).textSelection(.enabled) }
                            Text("仅记录耗时、进程内存和系统温度状态；不包含密钥或对话。峰值为应用进程累计值，温度状态不等于耗电测量。").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    if model.testing {
                        ProgressView(model.codexActivity.isEmpty ? "正在测试…" : model.codexActivity)
                        Button("停止测试", role: .cancel) { model.stopConnectionTest() }
                    }
                    if !model.testResult.isEmpty { Text(model.testResult).font(.callout).foregroundStyle(.secondary).accessibilityIdentifier("connectionTestResult") }
                } header: { Text("设备内运行") } footer: { Text("Codex 离线检查不需要 API Key。首次启动会准备约 179 MB 的运行组件，请保持应用在前台。") }
                Section("使用说明") {
                    Label("对话模型负责理解请求和调用工具", systemImage: "bubble.left.and.bubble.right")
                    Label("生图模型负责画图，图片保存在当前会话", systemImage: "photo.artframe")
                    Text("生图使用兼容 Images Generations 的接口；每个模型组的 API Key 独立保存在设备钥匙串。获取模型列表不代表模型支持工具调用或画图。").font(.footnote).foregroundStyle(.secondary)
                    Text(appVersion).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("appVersion")
                }
            }.formStyle(.grouped).navigationTitle("模型与设置")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
                .sheet(item: $editing) { group in GroupEditor(model: model, group: group) }
        }.frame(minWidth: 280, minHeight: 440).tint(FAStyle.accent)
            .onDisappear { model.stopConnectionTest() }
    }
    private func groups(_ kind: ModelGroup.Kind) -> some View {
        let groups = kind == .chat ? model.chatGroups : model.imageGroups
        return Section {
            if kind == .image {
                Toggle("在对话中启用生图", isOn: Binding(get: { model.imageGroup != nil }, set: { model.selectGroup($0 ? groups.first?.id : nil, kind: .image) }))
                    .disabled(groups.isEmpty || model.connectionBusy).accessibilityIdentifier("enableImages")
            }
            ForEach(groups) { group in
                HStack(alignment: .center, spacing: 12) {
                    Button { model.selectGroup(group.id, kind: kind) } label: {
                        Image(systemName: selected(group) ? "checkmark.circle.fill" : "circle").font(.title3).frame(width: 32, height: 44)
                    }.buttonStyle(.borderless).accessibilityLabel("使用" + group.name).disabled(model.connectionBusy)
                    Button { model.testResult = ""; editing = group } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) { Text(group.name).foregroundStyle(.primary); Text(group.connection.model.trimmed.isEmpty ? "尚未选择模型" : group.connection.model).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                            Spacer(minLength: 4); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }.frame(minHeight: 44)
                    }.buttonStyle(.borderless).accessibilityIdentifier("editGroup-" + group.id.uuidString).disabled(model.connectionBusy)
                }
            }
            Button { model.testResult = ""; editing = ModelGroup(name: kind == .chat ? "新的对话模型组" : "新的生图模型组", kind: kind) } label: {
                Label("添加" + kind.title + "组", systemImage: "plus.circle")
            }.disabled(model.connectionBusy).accessibilityIdentifier(kind == .chat ? "addChatGroup" : "addImageGroup")
        } header: { Label(kind.title + "组", systemImage: kind.symbol) }
    }
    private func selected(_ group: ModelGroup) -> Bool { group.kind == .chat ? model.configuration.chatID == group.id : model.configuration.imageID == group.id }
}

private struct FathomSettingsSection: View {
    @Bindable var model: AppModel
    @ViewState<SearchSettings> private var settings: SearchSettings
    @ViewState<String> private var key: String
    @ViewState<String> private var result = ""
    @ViewState<Bool> private var testing = false
    @ViewState<Task<Void, Never>?> private var testTask = nil
    init(model: AppModel) {
        self.model = model
        _settings = ViewState(initialValue: model.searchSettings)
        _key = ViewState(initialValue: model.searchKey)
    }
    var body: some View {
        Section {
            Toggle("使用 Fathom 搜索", isOn: $settings.enabled).disabled(model.connectionBusy || testing)
            TextField("搜索 API 根地址", text: $settings.endpoint).fieldInput().disabled(model.connectionBusy || testing)
                .accessibilityIdentifier("fathomEndpoint")
            SecureField("Fathom API Key（ft-…）", text: $key).apiKeyInput().disabled(model.connectionBusy || testing)
                .accessibilityIdentifier("fathomApiKey")
            Picker("搜索引擎", selection: $settings.engine) {
                ForEach(SearchSettings.Engine.allCases, id: \.self) { Text($0.title).tag($0) }
            }.disabled(model.connectionBusy || testing).accessibilityIdentifier("fathomEngine")
            Toggle("搜索失败时使用设备浏览器", isOn: $settings.browserFallback).disabled(model.connectionBusy || testing)
            Toggle("正文提取失败时使用设备浏览器", isOn: $settings.extractFallback).disabled(model.connectionBusy || testing)
            HStack {
                Button(testing ? "正在测试…" : "测试搜索") { test() }.disabled(testing || model.connectionBusy || key.trimmed.isEmpty)
                if testing { Button("停止", role: .cancel) { testTask?.cancel() } }
                Spacer()
                Button("保存搜索设置") { save() }.disabled(testing || model.connectionBusy)
            }.buttonStyle(.borderless)
            if !result.isEmpty { Text(result).font(.callout).foregroundColor(result.contains("成功") ? .secondary : .red).accessibilityIdentifier("fathomTestResult") }
        } header: { Label("联网搜索", systemImage: "magnifyingglass") } footer: {
            Text("Key 保存在设备钥匙串。“测试搜索”用当前引擎查询 golang，可能消耗 API 额度。")
        }
        .onDisappear { testTask?.cancel() }
    }
    private func save() {
        do { try model.saveSearchSettings(settings, key: key); result = "搜索设置已保存。" }
        catch { result = safeError(error) }
    }
    private func test() {
        guard !testing else { return }
        testing = true; result = "正在请求 Fathom 搜索…"
        let currentSettings = settings, currentKey = key
        testTask = Task {
            defer { testing = false; testTask = nil }
            do {
                let count = try await model.testSearchSettings(currentSettings, key: currentKey)
                guard !Task.isCancelled else { return }
                result = "Fathom 搜索成功，获得 \(count) 条可用结果。"
            } catch is CancellationError { result = "测试已停止。" }
            catch { result = safeError(error) }
        }
    }
}

private struct GroupEditor: View {
    @Bindable var model: AppModel
    @ViewState<ModelGroup> private var group: ModelGroup
    @ViewState<String> private var key: String
    @ViewState<Bool> private var activate: Bool
    @ViewState<Bool> private var fetching = false
    @ViewState<String> private var fetchResult = ""
    @ViewState<String> private var error = ""
    @ViewState<Bool> private var choosingModel = false
    @ViewState<Bool> private var deleting = false
    @ViewState<Task<Void, Never>?> private var fetchTask = nil
    @ViewState<UUID> private var fetchID = UUID()
    @FocusState private var focused: Field?
    @Environment(\.dismiss) private var dismiss
    private enum Field { case endpoint, key, model, name }
    @Environment(\.scenePhase) private var scenePhase
    init(model: AppModel, group: ModelGroup) {
        self.model = model; _group = ViewState(initialValue: group); _key = ViewState(initialValue: model.key(for: group))
        _activate = ViewState(initialValue: !model.configuration.groups.contains(where: { $0.id == group.id }) || (group.kind == .chat ? model.configuration.chatID == group.id : model.configuration.imageID == group.id))
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("连接") {
                    TextField("模型组名称", text: $group.name).focused($focused, equals: .name).accessibilityIdentifier("groupNameInput")
                    TextField("HTTPS 接口地址", text: $group.connection.endpoint).fieldInput().focused($focused, equals: .endpoint).accessibilityIdentifier("endpointInput")
                    SecureField("API Key", text: $key).apiKeyInput().focused($focused, equals: .key).accessibilityIdentifier("apiKeyInput")
                }.disabled(model.connectionBusy)
                Section {
                    Button { focused = nil; fetchModels() } label: {
                        HStack { Label(fetching ? "正在获取模型…" : "获取模型列表", systemImage: "arrow.triangle.2.circlepath"); Spacer(); if fetching { ProgressView().controlSize(.small) } }
                    }.disabled(model.connectionBusy || fetching || group.connection.endpoint.trimmed.isEmpty || key.trimmed.isEmpty).accessibilityIdentifier("fetchModels")
                    if fetching { Button("停止获取", role: .cancel) { cancelFetch(); fetchResult = "已停止获取，可重试或手动填写模型" } }
                    if !group.models.isEmpty {
                        Button { focused = nil; choosingModel = true } label: { Label("从 \(group.models.count) 个模型中选择", systemImage: "list.bullet") }.accessibilityIdentifier("chooseModel")
                    }
                    TextField("模型名称（也可手动填写）", text: $group.connection.model).fieldInput().focused($focused, equals: .model).accessibilityIdentifier("modelInput").disabled(model.connectionBusy)
                    if !fetchResult.isEmpty { Text(fetchResult).font(.callout).foregroundStyle(.secondary).accessibilityIdentifier("modelsResult") }
                } header: { Text("模型") } footer: { Text("只有点击“获取模型列表”才会请求接口。已保存的列表可直接使用，也可手动填写模型名称。") }
                if group.kind == .chat { chatOptions } else { imageOptions }
                Section {
                    Toggle("保存后使用此模型组", isOn: $activate).disabled(model.connectionBusy)
                    if !error.isEmpty { Text(error).font(.callout).foregroundStyle(.red).accessibilityIdentifier("groupError") }
                }
                if model.configuration.groups.contains(where: { $0.id == group.id }) {
                    Section { Button("删除模型组", role: .destructive) { deleting = true }.disabled(model.connectionBusy) }
                }
            }.formStyle(.grouped).navigationTitle(group.kind.title + "组")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.disabled(model.connectionBusy).accessibilityIdentifier("saveGroup") }
                }
                .sheet(isPresented: $choosingModel) { ModelSelectionView(models: group.models, selected: $group.connection.model) }
                .confirmationDialog("删除“\(group.name)”及其连接配置？研究记录会保留。", isPresented: $deleting, titleVisibility: .visible) {
                    Button("删除模型组", role: .destructive) { do { try model.removeGroup(group.id); dismiss() } catch { self.error = safeError(error) } }
                }
        }.frame(minWidth: 280, minHeight: 440)
            .onChange(of: group.connection.endpoint) { _, _ in invalidateModels() }
            .onChange(of: key) { _, _ in invalidateModels() }
            .onChange(of: scenePhase) { _, phase in if phase == .background { cancelFetch() } }
            .onDisappear { cancelFetch(); model.stopConnectionTest() }
    }
    private var chatOptions: some View {
        Section {
            Picker("调用方式", selection: $group.connection.transport) { ForEach(ConnectionSettings.Transport.allCases, id: \.self) { Text($0.title).tag($0) } }.accessibilityIdentifier("modelTransport")
            if group.connection.transport != .codexCLI {
                Toggle("流式显示回答", isOn: Binding(get: { group.connection.streaming != false }, set: { group.connection.streaming = $0 }))
                Text("不支持流式的服务可关闭此选项。工具只在完整接收并校验后执行。").font(.caption).foregroundStyle(.secondary)
            }
            Picker("推理强度", selection: $group.connection.effort) { Text("接口默认").tag(""); Text("低").tag("low"); Text("中").tag("medium"); Text("高").tag("high"); Text("极高").tag("xhigh") }.accessibilityIdentifier("reasoningEffort")
            Button("测试工具调用") { model.testConnection(group: group, key: key) }.disabled(model.connectionBusy).accessibilityIdentifier("testConnection")
            if model.testing { ProgressView(model.codexActivity.isEmpty ? "正在验证工具调用…" : model.codexActivity); Button("停止测试", role: .cancel) { model.stopConnectionTest() } }
            if !model.testResult.isEmpty { Text(model.testResult).font(.callout).foregroundStyle(.secondary).accessibilityIdentifier("connectionTestResult") }
        } header: { Text("对话与研究") } footer: { Text("测试会向模型发送一次工具请求。内置 Codex CLI 需要服务商支持 Responses 与结构化输出。") }
    }
    private var imageOptions: some View {
        Section {
            LabeledContent("协议", value: "Images Generations")
            Picker("图片尺寸", selection: $group.imageSize) {
                Text("接口默认").tag(""); Text("1024 × 1024").tag("1024x1024"); Text("1536 × 1024").tag("1536x1024"); Text("1024 × 1536").tag("1024x1536"); Text("1792 × 1024").tag("1792x1024"); Text("1024 × 1792").tag("1024x1792")
            }
            Picker("返回格式", selection: $group.imageResponseFormat) { Text("接口默认").tag(""); Text("Base64 图片").tag("b64_json"); Text("图片地址").tag("url") }
        } header: { Text("图片生成") } footer: { Text("使用独立生图接口和 Key。保存并启用后，在普通对话中说“帮我画一张…”。每次请求一张，按服务商标准计费；仅支持文字生成新图。参数不确定时保留接口默认。") }
            .disabled(model.connectionBusy)
    }
    private func save() { do { try model.saveGroup(group, key: key, activate: activate); dismiss() } catch { self.error = safeError(error) } }
    private func cancelFetch() { fetchID = UUID(); fetchTask?.cancel(); fetchTask = nil; fetching = false }
    private func invalidateModels() { cancelFetch(); group.models = []; fetchResult = ""; model.testResult = "" }
    private func fetchModels() {
        guard !model.connectionBusy, !fetching, !group.connection.endpoint.trimmed.isEmpty, !key.trimmed.isEmpty else { return }
        let endpoint = group.connection.endpoint, secret = key
        guard (try? Endpoint.resource(endpoint, path: "models")) != nil else { fetchResult = "请填写有效 HTTPS 接口地址"; return }
        let id = UUID(); fetchID = id; fetching = true; fetchResult = ""
        fetchTask = Task {
            do {
                let models = try await model.discoverModels(endpoint: endpoint, key: secret)
                guard !Task.isCancelled, id == fetchID, endpoint == group.connection.endpoint, secret == key else { return }
                group.models = models; fetchResult = "已获取 \(models.count) 个模型，点选后保存。"
                if group.connection.model.isEmpty, models.count == 1 { group.connection.model = models[0] }
            } catch {
                guard !Task.isCancelled, id == fetchID else { return }; fetchResult = safeError(error)
            }
            guard id == fetchID else { return }; fetching = false; fetchTask = nil
        }
    }
}

private struct ModelSelectionView: View {
    let models: [String]
    @Binding var selected: String
    @ViewState<String> private var search = ""
    @Environment(\.dismiss) private var dismiss
    private var filtered: [String] { search.trimmed.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(search.trimmed) } }
    var body: some View {
        NavigationStack {
            List(filtered, id: \.self) { name in
                Button { selected = name; dismiss() } label: { HStack { Text(name).foregroundStyle(.primary); Spacer(); if selected == name { Image(systemName: "checkmark").foregroundStyle(FAStyle.accent) } }.padding(.vertical, 4) }
            }.searchable(text: $search, prompt: "搜索模型名称").navigationTitle("选择模型")
                .overlay { if filtered.isEmpty { ContentUnavailableView.search(text: search) } }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.frame(minWidth: 280, minHeight: 440)
    }
}
