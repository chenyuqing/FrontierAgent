import SwiftUI
import UniformTypeIdentifiers
import FrontierCore

public struct FrontierRootView: View {
    @ViewState<AppModel> private var model: AppModel
    @ViewState<Destination> private var selection = .research
    @ViewState<Bool> private var history = false
    @ViewState<Bool> private var evidence = false
    @ViewState<ResearchSource?> private var selectedSource: ResearchSource?
    @ViewState<SessionSummary?> private var deletingSession: SessionSummary?
    @ViewState<String> private var historyQuery = ""
    @ViewState<String> private var historyFilter = "全部"
    @ViewState<SessionSummary?> private var renaming: SessionSummary?
    @ViewState<String> private var renameText = ""
    @ViewState<SourceDestination?> private var readingSource: SourceDestination?
    private let compactPreview: Bool
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif
    public init(model: AppModel = AppModel(), compactPreview: Bool = false) { _model = ViewState(initialValue: model); self.compactPreview = compactPreview }
    enum Destination: String, CaseIterable, Identifiable {
        case research, files, browser
        var id: Self { self }
        var title: String { switch self { case .research: "研究"; case .files: "资料"; case .browser: "浏览" } }
        var symbol: String { switch self { case .research: "sparkle.magnifyingglass"; case .files: "folder"; case .browser: "globe" } }
    }
    private var sidebar: Bool {
        #if os(iOS)
        width == .regular
        #else
        !compactPreview
        #endif
    }
    private var sidebarSelection: Binding<Destination?> {
        Binding(get: { selection }, set: { if let value = $0 { selection = value } })
    }
    public var body: some View {
        Group {
            if sidebar {
                NavigationSplitView {
                    List(selection: sidebarSelection) {
                        Section { ForEach(Destination.allCases) { item in Label(item.title, systemImage: item.symbol).tag(item) } }
                        Section("最近研究") {
                            ForEach(model.sessions.prefix(20)) { session in
                                sessionRow(session)
                            }
                        }
                    }.navigationTitle("Frontier")
                        .toolbar { ToolbarItem { Button { model.newSession(); selection = .research } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("新建研究").disabled(model.session.running || model.importingFiles || model.loadingHistory) } }
                        .safeAreaInset(edge: .bottom) { Button { model.showSettings = true } label: { Label("模型与设置", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity, alignment: .leading).padding() }.buttonStyle(.plain) }
                        .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 320)
                        .alert("删除对话？", isPresented: deletionPresented) { deletionActions } message: { Text(deletionMessage) }
                } detail: {
                    GeometryReader { geometry in
                        HStack(spacing: 0) {
                            NavigationStack { destination(selection) }.frame(maxWidth: .infinity)
                            if let source = readingSource {
                                Divider()
                                SourceBrowserPanel(url: source.url, close: { readingSource = nil })
                                    .frame(width: min(420, max(280, geometry.size.width * 0.43)))
                            }
                        }
                    }
                }
            } else {
                TabView(selection: $selection) {
                    ForEach(Destination.allCases) { item in
                        NavigationStack { destination(item) }.tabItem { Label(item.title, systemImage: item.symbol) }.tag(item)
                    }
                }
            }
        }
        .tint(FAStyle.accent)
        .sheet(isPresented: $model.showSettings) { SettingsView(model: model) }
        .sheet(item: Binding(get: { sidebar ? nil : readingSource }, set: { readingSource = $0 })) { source in
            SourceBrowserPanel(url: source.url, close: { readingSource = nil })
        }
        .sheet(isPresented: $history) { historyView }
        .sheet(isPresented: $evidence) { EvidenceView(notebook: model.session.notebook, open: { evidence = false; showURL($0) }) }
        .sheet(item: $selectedSource) { source in SourceView(source: source, open: { selectedSource = nil; showURL(source.url) }) }
        .alert("提示", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) { Button("好") { model.notice = nil } } message: { Text(model.notice ?? "") }
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "fa-source" {
                let id = (url.host ?? "").uppercased()
                if let source = model.session.notebook?.sources.first(where: { $0.id == id }) { selectedSource = source }
                return .handled
            }
            if url.scheme == "https" { showURL(url.absoluteString); return .handled }
            return .discarded
        })
        .onChange(of: scenePhase, initial: true) { _, phase in
            model.sceneActivityChanged(phase == .active)
            if phase == .background { model.backgrounded() } else if phase == .active { model.foregrounded() }
        }
    }
    @ViewBuilder private func destination(_ item: Destination) -> some View {
        Group {
            switch item {
            case .research: ResearchView(model: model, showEvidence: { evidence = true }).disabled(model.loadingHistory)
            case .files: FilesView(model: model)
            case .browser: BrowserView(model: model)
            }
        }
        .navigationTitle(item == .research ? "Frontier" : item.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if item == .research {
                    Button { model.persist(); history = true } label: { Image(systemName: "clock.arrow.circlepath") }.accessibilityLabel("研究历史").disabled(model.loadingHistory)
                }
                if item == .research && !sidebar {
                    Button { model.newSession() } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("新建研究").disabled(model.session.running || model.importingFiles || model.loadingHistory)
                }
                Button { model.showSettings = true } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("模型与设置")
            }
        }
    }
    private func showURL(_ value: String) {
        do { readingSource = SourceDestination(url: try Endpoint.web(value).absoluteString) }
        catch { model.notice = safeError(error) }
    }
    private var filteredHistory: [SessionSummary] {
        model.sessions.filter { (historyFilter == "全部" || $0.state == historyFilter) &&
            (historyQuery.trimmed.isEmpty || $0.title.localizedStandardContains(historyQuery) || $0.preview.localizedStandardContains(historyQuery)) }
    }
    private var historyView: some View {
        NavigationStack {
            List {
                Picker("状态", selection: $historyFilter) { ForEach(["全部", "完成", "中断", "草稿"], id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
                ForEach(filteredHistory) { item in sessionRow(item) }
                if filteredHistory.isEmpty && !model.sessions.isEmpty { Text("没有匹配的记录").foregroundStyle(.secondary) }
            }.searchable(text: $historyQuery, prompt: "搜索标题或摘要").overlay { if model.sessions.isEmpty { ContentUnavailableView("还没有研究记录", systemImage: "clock", description: Text("你的研究会自动保存在设备上。")) } }
                .navigationTitle("研究历史").toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { history = false }.accessibilityIdentifier("closeHistory") } }
                .alert("删除对话？", isPresented: deletionPresented) { deletionActions } message: { Text(deletionMessage) }
        }.frame(minWidth: 280, minHeight: 400)
    }
    private var deletionPresented: Binding<Bool> {
        Binding(get: { deletingSession != nil }, set: { if !$0 { deletingSession = nil } })
    }
    private var deletionMessage: String {
        "“\(deletingSession?.title ?? "")”的对话、研究记录、导入资料副本、报告和生成图片将永久删除。已导出到其他位置的文件及模型设置不受影响。"
    }
    @ViewBuilder private var deletionActions: some View {
        Button("取消", role: .cancel) { deletingSession = nil }
        Button("删除", role: .destructive) {
            guard let item = deletingSession else { return }
            do { try model.deleteSession(item.id) } catch { model.notice = safeError(error) }
            deletingSession = nil
        }.accessibilityIdentifier("confirmDeleteSession")
    }
    private func sessionRow(_ item: SessionSummary) -> some View {
        HStack(spacing: 8) {
            Button { model.select(item.id); history = false; selection = .research } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).foregroundStyle(.primary).lineLimit(2)
                    HStack {
                        Text(item.updatedAt, style: .date)
                        Text("· " + item.state)
                        if model.session.id == item.id { Text("· 当前对话") }
                    }.font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(role: .destructive) { deletingSession = item } label: {
                Image(systemName: "trash").frame(width: 44, height: 44)
            }.buttonStyle(.borderless).accessibilityLabel("删除对话：" + item.title)
                .accessibilityIdentifier("deleteSession-" + item.id.uuidString)
        }.disabled(model.session.running || model.importingFiles || model.loadingHistory)
            .contextMenu {
                Button("重命名", systemImage: "pencil") { renameText = item.title; renaming = item }
            }
            .alert("重命名研究", isPresented: Binding(get: { renaming?.id == item.id }, set: { if !$0 { renaming = nil } })) {
                TextField("标题", text: $renameText)
                Button("取消", role: .cancel) { renaming = nil }
                Button("保存") { do { try model.renameSession(item.id, title: renameText) } catch { model.notice = safeError(error) }; renaming = nil }
            }
    }
}

private struct ResearchView: View {
    @Bindable var model: AppModel
    @ViewState<Bool> private var switchingModel = false
    var showEvidence: () -> Void
    @FocusState private var composing: Bool
    private struct Grouping: Identifiable { var id: UUID; var items: [TranscriptItem]; var steps: Bool }
    private var groups: [Grouping] {
        var result: [Grouping] = []
        for item in model.session.messages {
            let step = item.role == "tool" || item.role == "progress"
            if step, result.last?.steps == true { result[result.count - 1].items.append(item) } else { result.append(Grouping(id: item.id, items: [item], steps: step)) }
        }
        return result
    }
    var body: some View {
        ConversationNavigation(sessionID: model.session.id, orderedIDs: groups.map(\.id), anchors: model.session.messages.filter { $0.role == "user" }.map { MessageAnchor(id: $0.id, text: $0.text) }) {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if model.session.messages.isEmpty { welcome }
                    if let notebook = model.session.notebook { researchCard(notebook) }
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 0) {
                            if group.steps { StepGroup(items: group.items, model: model) } else if let item = group.items.first { message(item) }
                        }.id(group.id).modifier(ConversationMessageTracking(id: group.id))
                    }
                    if !model.streamedText.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(model.session.mode == .research ? "研究过程 · 尚未复核" : "正在回答", systemImage: "text.bubble").font(.caption).foregroundStyle(.secondary)
                            MarkdownView(text: model.streamedText)
                        }.accessibilityIdentifier("streamedReply")
                    }
                    if model.session.running {
                        HStack(alignment: .top, spacing: 10) {
                            ProgressView().controlSize(.small)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(model.session.status)
                                if !model.codexActivity.isEmpty { Text(model.codexActivity).font(.caption) }
                                if !model.backgroundStatus.isEmpty { Text(model.backgroundStatus).font(.caption).accessibilityIdentifier("backgroundStatus") }
                            }.font(.callout).foregroundStyle(.secondary)
                        }.accessibilityElement(children: .combine)
                    }
                    #if DEBUG && os(iOS)
                    if !model.backgroundFixtureResult.isEmpty { Text(model.backgroundFixtureResult).accessibilityIdentifier("backgroundFixtureResult") }
                    #endif
                }.frame(maxWidth: 780, alignment: .leading).padding(.leading, 20).padding(.trailing, 44).padding(.vertical, 24).frame(maxWidth: .infinity)
        }.id(model.session.id).background(FAStyle.background).safeAreaInset(edge: .bottom, spacing: 0) { composer }
    }
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 23) {
            Label("FRONTIER AGENT", systemImage: "sparkle").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(FAStyle.accent)
            Text("让好奇心，\n走得更远。").font(.system(.largeTitle, design: .serif, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text("从一个问题出发，追溯来源、核对证据，留下值得信任的答案。").font(.body).foregroundStyle(.secondary).lineSpacing(4)
            VStack(alignment: .leading, spacing: 12) {
                Label(model.hasConfiguredModel ? "模型已配置" : "先连接一个模型", systemImage: model.hasConfiguredModel ? "checkmark.circle" : "1.circle").font(.headline)
                if !model.hasConfiguredModel {
                    Text("填写接口地址和密钥，选择模型后即可开始。连接测试由你主动发起。").font(.subheadline).foregroundStyle(.secondary)
                    Button("配置模型") { model.showSettings = true }.buttonStyle(.borderedProminent)
                } else {
                    Button("测试当前模型的工具调用") { model.testConnection(group: model.configuration.chat, key: model.key) }.disabled(model.connectionBusy)
                    if !model.testResult.isEmpty { Text(model.testResult).font(.caption).foregroundStyle(.secondary) }
                    Button("试一个短任务") { model.session.mode = .chat; model.session.draft = "请用三句话介绍你能怎样帮助我阅读和核对资料。" }.disabled(model.connectionBusy)
                }
            }.padding(16).background(FAStyle.card, in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 10) {
                Text("试试这些问题").font(.headline)
                Text("参考 Apodex 研究示例 · 推荐深度研究").font(.caption).foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(ResearchExample.featured) { example in
                        exampleSuggestion(example)
                        if example != ResearchExample.featured.last { Divider().padding(.leading, 50) }
                    }
                }.background(FAStyle.card, in: RoundedRectangle(cornerRadius: 18))
                DisclosureGroup("更多研究示例 · 医学专题") {
                    VStack(spacing: 0) {
                        ForEach(ResearchExample.medical) { example in exampleSuggestion(example) }
                    }
                }.font(.subheadline).padding(16).background(FAStyle.card, in: RoundedRectangle(cornerRadius: 18))
                Text("点击填入问题，可编辑后发送。日期按选择当天生成。").font(.caption).foregroundStyle(.secondary)
            }
            Text("从自己的问题出发").font(.headline)
            VStack(spacing: 0) {
                suggestion("比较与决策", detail: "比较两种方案，整理依据与取舍", symbol: "arrow.left.arrow.right", prompt: "请比较以下两种方案的适用场景、成本与局限，并给出有来源的建议：")
                Divider().padding(.leading, 50)
                suggestion("梳理一个主题", detail: "从不同来源理解来龙去脉", symbol: "text.magnifyingglass", prompt: "请研究以下主题，拆解关键问题，核对不同来源，并标明仍不确定之处：")
            }.background(FAStyle.card, in: RoundedRectangle(cornerRadius: 18))
            Label("设备独立运行 · 研究自动保存", systemImage: "iphone").font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 22)
    }
    private func exampleSuggestion(_ example: ResearchExample) -> some View {
        let symbol: String = switch example {
        case .fed: "chart.line.uptrend.xyaxis"
        case .architectures: "cpu"
        case .euPolicy: "building.columns"
        case .glp1, .combination: "heart.text.square"
        }
        return suggestion(example.title, detail: example.category, symbol: symbol, prompt: { example.prompt() })
            .accessibilityIdentifier("researchExample-" + example.id)
    }
    private func suggestion(_ title: String, detail: String, symbol: String, prompt: String) -> some View {
        suggestion(title, detail: detail, symbol: symbol, prompt: { prompt })
    }
    private func suggestion(_ title: String, detail: String, symbol: String, prompt: @escaping () -> String) -> some View {
        Button { model.session.draft = prompt(); composing = true } label: {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: symbol).foregroundStyle(FAStyle.accent).frame(width: 24).padding(.top, 2)
                VStack(alignment: .leading, spacing: 5) { Text(title).font(.headline).foregroundStyle(.primary); Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
                Spacer(minLength: 0); Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
            }.padding(17).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func researchCard(_ notebook: ResearchNotebook) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) { Label(notebook.phaseTitle, systemImage: notebook.done ? "checkmark.seal" : "circle.dotted").font(.headline); Spacer(minLength: 8); Text("R\(notebook.revision)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            if !notebook.questions.isEmpty {
                DisclosureGroup("\(notebook.questions.count) 个问题 · \(notebook.sources.count) 份来源 · \(notebook.notes.count) 条证据") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(notebook.questions) { question in HStack(alignment: .top) { Text(question.id).font(.caption.monospaced()).foregroundStyle(FAStyle.accent); Text(question.question).font(.subheadline) } }
                    }.padding(.top, 12)
                }.font(.subheadline).foregroundStyle(.secondary)
            }
            HStack {
                Button("查看证据", systemImage: "quote.bubble", action: showEvidence).font(.subheadline).disabled(notebook.sources.isEmpty)
                Spacer()
                if notebook.done { PDFExportButton(model: model, path: notebook.reportPath) }
                if let url = model.fileURL(notebook.reportPath), notebook.done { ShareLink(item: url) { Label("原文", systemImage: "square.and.arrow.up") }.font(.subheadline) }
            }
        }.padding(18).background(FAStyle.card, in: RoundedRectangle(cornerRadius: 18))
    }
    @ViewBuilder private func message(_ item: TranscriptItem) -> some View {
        if item.role == "image", let path = item.imagePath, let url = model.fileURL(path) {
            GeneratedImageView(url: url, prompt: item.text)
        } else if item.role == "user" {
            HStack { Spacer(minLength: 24); VStack(alignment: .trailing, spacing: 2) { MarkdownView(text: item.text); MessageCopyButton(text: item.text, role: item.role, id: item.id) }.padding(16).background(FAStyle.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 18)) }
        } else if item.role == "notice" { Label(item.text, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary).padding(16).frame(maxWidth: .infinity, alignment: .leading).background(FAStyle.fill, in: RoundedRectangle(cornerRadius: 14)) }
        else { VStack(alignment: .leading, spacing: 2) { MarkdownView(text: item.text); MessageCopyButton(text: item.text, role: item.role, id: item.id) } }
    }
    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.loadingHistory { ProgressView("正在载入研究记录…").font(.caption) }
            if model.session.running || model.canRetry { TaskSummaryView(model: model) }
            HStack(spacing: 16) {
                Menu {
                    Picker("工作方式", selection: $model.session.mode) { ForEach(WorkMode.allCases, id: \.self) { Text($0.title + " · " + $0.detail).tag($0) } }
                    if model.session.mode == .research { Picker("研究范围", selection: $model.session.scope) { ForEach(ResearchScope.allCases, id: \.self) { Text($0.title).tag($0) } } }
                } label: { Label(model.session.mode.title, systemImage: "chevron.down").font(.subheadline.weight(.medium)) }
                .disabled(model.session.running || !model.session.messages.isEmpty).accessibilityIdentifier("workMode")
                Spacer(minLength: 4)
                Button { switchingModel = true } label: {
                    HStack(spacing: 5) { Text(model.settings.model.trimmed.isEmpty ? "选择模型" : model.settings.model).lineLimit(1); Image(systemName: "chevron.up.chevron.down") }.font(.caption).foregroundStyle(.secondary)
                }.disabled(model.connectionBusy).accessibilityLabel("切换模型").accessibilityIdentifier("switchModel")
            }
            if let image = model.imageGroup { Label("生图 · " + image.name + " · " + image.connection.model, systemImage: "photo.artframe").font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            if model.canRetry {
                Button { composing = false; model.retryLastRequest() } label: {
                    HStack {
                        Label("重试上次请求", systemImage: "arrow.clockwise")
                        Spacer(minLength: 8)
                        Text(model.settings.model.trimmed.isEmpty ? "选择模型" : model.settings.model).font(.caption).lineLimit(1)
                    }.font(.subheadline.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 11)
                        .background(FAStyle.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain).foregroundStyle(FAStyle.accent).accessibilityIdentifier("retryRequest")
            }
            HStack(alignment: .bottom, spacing: 12) {
                TextField(model.session.notebook == nil ? "想研究什么？" : "补充问题，或输入“继续”…", text: $model.session.draft, axis: .vertical)
                    .disabled(model.loadingHistory).textFieldStyle(.plain).lineLimit(1...6).focused($composing).padding(.vertical, 11).accessibilityIdentifier("researchInput")
                if model.session.running {
                    Button { model.stop() } label: { Image(systemName: "stop.fill").frame(width: 44, height: 44).background(FAStyle.fill, in: Circle()) }.buttonStyle(.plain).accessibilityLabel("停止研究")
                } else {
                    Button { composing = false; model.send() } label: { Image(systemName: "arrow.up").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(model.canSend ? FAStyle.accent : Color.gray.opacity(0.35), in: Circle()) }.buttonStyle(.plain).disabled(!model.canSend).accessibilityLabel("开始研究").accessibilityIdentifier("sendResearch")
                }
            }.padding(.horizontal, 14).padding(.vertical, 5).background(FAStyle.card, in: RoundedRectangle(cornerRadius: 22)).overlay(RoundedRectangle(cornerRadius: 22).stroke(.primary.opacity(0.07), lineWidth: 1))
        }.frame(maxWidth: 780).padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: .infinity).background(.bar)
            .sheet(isPresented: $switchingModel) { ModelSwitchView(model: model) }
    }
}
private struct StepGroup: View {
    let items: [TranscriptItem]
    @Bindable var model: AppModel
    var body: some View {
        let steps = items.filter { $0.role == "tool" }
        let failed = steps.filter { $0.success == false }.count
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(items) { item in
                    if item.role == "tool" {
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(item.detail ?? "").font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                if item.success == false, ["web_search", "web_open", "read_file"].contains(item.toolName ?? ""), item.toolTarget?.isEmpty == false {
                                    HStack {
                                        Button("重新查找并继续") { model.continueAfterFailure(item, alternate: false) }
                                        if item.toolName != "read_file" { Button("换来源继续") { model.continueAfterFailure(item, alternate: true) } }
                                    }.buttonStyle(.bordered).disabled(model.session.running || model.importingFiles || model.loadingHistory)
                                    Text("保留已有证据，交给模型继续处理此处失败；运行中请先停止任务。").font(.caption2).foregroundStyle(.secondary)
                                }
                            }.padding(.top, 8)
                        } label: {
                            HStack(alignment: .top) {
                                Image(systemName: item.success == true ? "checkmark.circle" : "exclamationmark.circle")
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.text)
                                    if let target = item.toolTarget, !target.isEmpty { Text(URL(string: target)?.host ?? target).font(.caption).lineLimit(2) }
                                }
                                Spacer(minLength: 4)
                                if let elapsed = item.elapsedSeconds { Text(String(format: "%.1f 秒", elapsed)).font(.caption.monospacedDigit()) }
                            }.foregroundStyle(item.success == true ? Color.secondary : FAStyle.accent)
                        }
                    } else { Text(item.text).font(.subheadline).foregroundStyle(.secondary) }
                }
            }.padding(.top, 12)
        } label: { Label("\(steps.count) 个研究步骤 · \(steps.count - failed) 成功" + (failed > 0 ? " · \(failed) 失败" : ""), systemImage: "list.bullet.rectangle").font(.subheadline.weight(.medium)).foregroundStyle(.secondary) }
    }
}
