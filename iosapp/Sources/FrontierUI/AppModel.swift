import Foundation
import SwiftUI
import Security
import FrontierCore
import FrontierRichText
import FrontierCodex
#if os(iOS)
import UIKit
#endif

enum KeyVault {
    static let service = "ai.frontier.native-ios"
    static func read(account: String = "model-api-key") throws -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var value: CFTypeRef?; let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let bytes = value as? Data else { throw FAError("无法读取钥匙串，请解锁设备后重试") }
        return String(decoding: bytes, as: UTF8.self)
    }
    static func write(_ key: String, account: String = "model-api-key") throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        let data: [String: Any] = [kSecValueData as String: Data(key.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query.merging(data) { _, b in b } as CFDictionary, nil) == errSecSuccess else { throw FAError("无法保存 API Key 到钥匙串") }
        } else if status != errSecSuccess { throw FAError("无法更新钥匙串") }
    }
}
@MainActor @Observable public final class AppModel {
    public var session = ResearchSession() {
        didSet {
            if oldValue.id != session.id {
                importResults = []; importStatus = ""
            } else if oldValue.draft != session.draft { scheduleDraftSave() }
            if loadingHistory { editedDuringLoad = true }
        }
    }
    public var sessions: [SessionSummary] = []
    public private(set) var loadingHistory = false
    private var draftSave: Task<Void, Never>?
    private var savedDraft: (UUID, String)?
    private var editedDuringLoad = false
    private var fileMutationCount = -1
    public var files: [WorkspaceFile] = []
    public private(set) var configuration = ModelConfiguration()
    public private(set) var searchSettings = SearchSettings()
    public var searchKey = ""
    private var groupKeys: [UUID: String] = [:]
    private var configurationReady = false
    public var settings: ConnectionSettings { configuration.chat.connection }
    public var key: String { groupKeys[configuration.chatID] ?? "" }
    public var chatGroups: [ModelGroup] { configuration.groups.filter { $0.kind == .chat } }
    public var imageGroups: [ModelGroup] { configuration.groups.filter { $0.kind == .image } }
    public var imageGroup: ModelGroup? { configuration.image }
    public var imageAvailability: ImageModelAvailability {
        guard !imageGroups.isEmpty else { return .notConfigured }
        guard let group = imageGroup else { return .disabled }
        return key(for: group).trimmed.isEmpty ? .missingKey : .ready
    }
    public func key(for group: ModelGroup) -> String { groupKeys[group.id] ?? "" }
    public var connectionBusy: Bool { session.running || testing }
    private static func account(_ id: UUID) -> String { "model-group-" + id.uuidString }
    public var notice: String?
    public var testing = false
    public var testResult = ""
    public var streamedText = ""
    public var requestStartedAt: Date?
    public var firstTextSeconds: Double?
    public var backgroundStatus = ""
    public var showSettings = false
    public let browser = WebReader()
    public let readingBrowser = WebReader()
    private let isolated: Bool
    private let modelOverride: (any ModelServing)?
    private var store: SessionStore?
    private var task: Task<Void, Never>?
    private var connectionTest: Task<Void, Never>?
    #if os(iOS)
    private var backgroundID = UIBackgroundTaskIdentifier.invalid
    private let continuedResearch = ContinuedResearch()
    private var backgroundTesting = false
    private var sceneIsActive = false
    private var requestKeepsScreenAwake = false
    #if DEBUG
    public var backgroundFixtureResult = ""
    #endif
    #endif
    public init(root: URL? = nil, isolated: Bool = false, demo: Bool = false, modelOverride: (any ModelServing)? = nil) {
        self.isolated = isolated
        self.modelOverride = isolated ? modelOverride : nil
        do {
            let root = root ?? (isolated ? FileManager.default.temporaryDirectory.appendingPathComponent("FA-preview-" + UUID().uuidString) : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FrontierNative"))
            let store = try SessionStore(root: root); self.store = store
            let groupURL = root.appendingPathComponent("model-groups.json")
            let searchURL = root.appendingPathComponent("search-settings.json")
            if FileManager.default.fileExists(atPath: searchURL.path) {
                searchSettings = try JSONDecoder().decode(SearchSettings.self, from: Data(contentsOf: searchURL))
                searchKey = isolated ? "" : try KeyVault.read(account: "fathom-search-api-key")
            }
            if FileManager.default.fileExists(atPath: groupURL.path) {
                var loaded = try JSONDecoder().decode(ModelConfiguration.self, from: Data(contentsOf: groupURL))
                try loaded.normalize(); configuration = loaded
                for group in configuration.groups { groupKeys[group.id] = isolated ? "" : try KeyVault.read(account: Self.account(group.id)) }
            } else {
                let legacyURL = root.appendingPathComponent("connection.json")
                let legacy = FileManager.default.fileExists(atPath: legacyURL.path) ? try JSONDecoder().decode(ConnectionSettings.self, from: Data(contentsOf: legacyURL)) : ConnectionSettings()
                configuration = ModelConfiguration(legacy: legacy)
                let oldKey = isolated ? "" : try KeyVault.read()
                groupKeys[configuration.chatID] = oldKey
                if !isolated { try KeyVault.write(oldKey, account: Self.account(configuration.chatID)) }
                try JSONEncoder().encode(configuration).write(to: groupURL, options: .atomic)
            }
            configurationReady = true
            // Remove the old untouched placeholder; saved provider models remain user choices.
            let placeholderIDs = configuration.groups.filter {
                $0.name == "默认对话" && $0.kind == .chat && $0.connection.model == "deepseek-chat" &&
                $0.connection.endpoint.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "https://api.deepseek.com/v1" &&
                $0.models.isEmpty && key(for: $0).trimmed.isEmpty
            }.map(\.id)
            if !placeholderIDs.isEmpty {
                var next = configuration
                for index in next.groups.indices where placeholderIDs.contains(next.groups[index].id) { next.groups[index].connection.model = "" }
                if placeholderIDs.contains(next.chatID), let replacement = next.groups.first(where: { $0.kind == .chat && !$0.connection.model.trimmed.isEmpty && !key(for: $0).trimmed.isEmpty }) { next.chatID = replacement.id }
                try writeConfiguration(next)
            }
            if isolated || demo {
                sessions = try store.summaries()
                if let last = sessions.first { session = try store.load(last.id) }
                if demo { try loadDemo(store) }
                refreshFiles()
            } else {
                loadingHistory = true
                Task { [weak self] in
                    guard let self else { return }
                    defer {
                        self.loadingHistory = false
                        if self.editedDuringLoad { self.persist() }
                    }
                    do {
                        self.sessions = try await store.summariesAsync()
                        if !self.editedDuringLoad, let last = self.sessions.first {
                            let loaded = try await store.loadAsync(last.id)
                            if !self.editedDuringLoad {
                                self.session = loaded
                                self.editedDuringLoad = false
                            }
                        }
                        self.refreshFiles()
                        let warnings = store.takeWarnings()
                        if !warnings.isEmpty { self.notice = warnings.joined(separator: "\n") }
                    } catch { self.notice = safeError(error) }
                }
            }
        } catch { notice = safeError(error) }
    }
    private func loadDemo(_ store: SessionStore) throws {
        session = ResearchSession(); session.title = "如何判断一份研究是否可靠？"; session.scope = .documents
        let workspace = try store.workspace(session.id)
        let passage = "研究结论应回到原始资料核对，明确区分直接证据、推断与尚未解决的问题。多个网站转载同一份资料，并不构成独立证据。"
        _ = try workspace.importText(name: "研究方法.txt", data: Data(passage.utf8))
        var notebook = ResearchNotebook(goal: session.title, scope: .documents)
        _ = try notebook.plan(["questions": ["如何核对来源与结论？", "怎样识别研究的局限？"]])
        try notebook.beforeRead("read_file", args: ["path": "inputs/研究方法.txt"])
        _ = try notebook.observed("read_file", args: ["path": "inputs/研究方法.txt"], result: workspace.readPage("inputs/研究方法.txt"))
        for q in ["Q1", "Q2"] { _ = try notebook.record(["question_id": .string(q), "source_id": "S1", "finding": "回到原文核对，并说明推断与证据的边界。", "quote": .string(passage)]) }
        _ = try notebook.assess(["status": "ready", "assessment": "两个问题均有原文支持；本示例只有一份导入资料。", "limitations": "演示数据，仅用于检查原生界面。"])
        _ = try notebook.finish(["content": "# 让结论有据可查\n\n可靠的研究，始于**可追溯的来源**，也需要诚实地说明未知之处。[S1]\n\n## 三个值得检查的细节\n\n- **回到原文**：检查结论是否被资料直接支持。\n- **确认独立性**：多个网站可能转述同一来源。\n- **说明局限**：区分事实、推断和待验证的问题。[S1]\n\n| 检查项 | 阅读时关注什么 |\n| --- | --- |\n| 证据 | 原始出处与连续原文 |\n| 判断 | 是否存在相反解释 |\n| 局限 | 哪些问题尚未解决 |"], workspace: workspace)
        session.notebook = notebook; session.status = notebook.phaseTitle
        session.messages = [TranscriptItem(role: "user", text: session.title), TranscriptItem(role: "tool", text: "阅读导入资料", detail: "已保存来源 S1 的原文。", success: true), TranscriptItem(role: "tool", text: "记录证据并复核", detail: "两个问题均已覆盖。", success: true), TranscriptItem(role: "report", text: notebook.report)]
        try store.save(session); sessions = try store.summaries()
    }
    public var hasConfiguredModel: Bool { configurationReady && !settings.model.trimmed.isEmpty && !key.trimmed.isEmpty }
    public var canSend: Bool { !loadingHistory && session.pendingTools == nil && !session.running && !importingFiles && !testing && !session.draft.trimmed.isEmpty && store != nil && configurationReady }
    public var canRetry: Bool { !loadingHistory && !importingFiles && !connectionBusy && store != nil && configurationReady && session.retryRequest != nil }
    public func refreshFiles() { do { files = try store?.workspace(session.id).list() ?? [] } catch { notice = safeError(error) } }
    public func persist() {
        guard !loadingHistory else { return }
        draftSave?.cancel(); flushDraft()
        if !session.running { session.updatedAt = Date() }
        let summary = SessionSummary(session)
        if let index = sessions.firstIndex(where: { $0.id == summary.id }) { sessions[index] = summary } else { sessions.append(summary) }
        sessions.sort { $0.updatedAt > $1.updatedAt }
        guard !session.running, let store else { return }
        if isolated { do { try store.save(session) } catch { notice = safeError(error) } }
        else {
            store.enqueueSave(session) { [weak self] error in
                if let error { Task { @MainActor in self?.notice = error } }
            }
        }
    }
    public func newSession() { guard !loadingHistory, !session.running, !importingFiles else { return }; persist(); session = ResearchSession(); refreshFiles() }
    public func deleteSession(_ id: UUID) throws {
        guard !loadingHistory, !session.running, !importingFiles else { throw FAError("请先等待加载或停止当前任务再删除会话") }
        guard let store else { throw FAError("会话存储暂不可用") }
        try store.delete(id)
        if session.id == id {
            session = ResearchSession()
            files = []
            refreshFiles()
        }
        sessions = try store.summaries()
    }
    public func select(_ id: UUID) {
        guard !loadingHistory, !session.running, !importingFiles, let store else { return }; persist()
        if isolated {
            do { session = try store.load(id); refreshFiles() } catch { notice = safeError(error) }
        } else {
            editedDuringLoad = false; loadingHistory = true
            Task {
                defer {
                    loadingHistory = false
                    if editedDuringLoad { persist() }
                }
                do {
                    let loaded = try await store.loadAsync(id)
                    guard !editedDuringLoad else { return }
                    session = loaded; editedDuringLoad = false; refreshFiles()
                }
                catch { notice = safeError(error) }
            }
        }
    }
    private func scheduleDraftSave() {
        draftSave?.cancel()
        let id = session.id
        draftSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, self.session.id == id else { return }
            if self.session.running { self.flushDraft() } else { self.persist() }
        }
    }
    private func flushDraft() {
        guard let store, savedDraft?.0 != session.id || savedDraft?.1 != session.draft else { return }
        let id = session.id, text = session.draft
        if isolated {
            do { try store.saveDraft(text, id: id); savedDraft = (id, text) } catch { notice = safeError(error) }
        } else {
            savedDraft = (id, text)
            store.enqueueDraft(text, id: id) { [weak self] error in
                if let error {
                    Task { @MainActor in
                        guard let self else { return }
                        if self.savedDraft?.0 == id && self.savedDraft?.1 == text { self.savedDraft = nil }
                        self.notice = error
                    }
                }
            }
        }
    }
    public func renameSession(_ id: UUID, title: String) throws {
        guard !loadingHistory, !session.running, !importingFiles, let store else { return }
        let title = title.trimmed
        guard !title.isEmpty, title.count <= 100 else { throw FAError("标题需要 1–100 个字符") }
        if id == session.id { session.title = title; persist() }
        else { var value = try store.load(id); value.title = title; try store.save(value); sessions = try store.summaries() }
    }
    public var codexStatus: String { EmbeddedCodex.status }
    public var runtimeMeasurements: [String] { EmbeddedCodex.shared.measurements.map(\.summary) }
    public var codexActivity: String { EmbeddedCodex.shared.activity }
    private func modelClient(group: ModelGroup? = nil, apiKey: String? = nil) throws -> any ModelServing {
        if isolated {
            guard let modelOverride else { throw FAError("界面预览模式不发送网络请求") }
            return modelOverride
        }
        let settings = group?.connection ?? self.settings
        let key = apiKey ?? self.key
        if settings.transport == .codexCLI {
            guard EmbeddedCodex.available else { throw FAError("此构建缺少 Codex 运行组件，请使用包含内置 CLI 的安装包") }
            return CodexCliClient(settings: settings, key: key)
        }
        return ModelClient(settings: settings, key: key)
    }
    public func send(_ explicit: String? = nil) {
        browser.configureSearch(settings: searchSettings, key: searchKey)
        startRequest(explicit ?? session.draft, resuming: false)
    }
    public func retryLastRequest() {
        guard canRetry, let request = session.retryRequest else { return }
        browser.configureSearch(settings: searchSettings, key: searchKey)
        startRequest(request, resuming: true)
    }
    private func startRequest(_ message: String, resuming: Bool) {
        guard !importingFiles else { return }
        guard !loadingHistory, !session.running, !testing, let store else { return }
        guard !message.trimmed.isEmpty else { return }
        guard resuming || session.pendingTools == nil else { notice = "请先重试并结算上次中断的工具"; return }
        guard !key.trimmed.isEmpty else { showSettings = true; return }
        do {
            _ = try settings.url()
            let identity = configuration.chatID.uuidString + "|" + settings.endpoint + "|" + settings.model + "|" + settings.transport.rawValue
            if session.modelIdentity != identity {
                session.history = ModelCodec.portableHistory(session.history)
                if let pending = session.pendingTools { session.pendingTools?.message = ModelCodec.portableHistory([pending.message])[0] }
                session.modelIdentity = identity
            }
            let imageClient: (any ImageGenerating)?
            if let group = imageGroup, !key(for: group).trimmed.isEmpty {
                imageClient = ImageGenerationClient(group: group, key: key(for: group))
            } else { imageClient = nil }
            let initialSteps = session.history.filter { $0["role"].string == "assistant" || $0["role"].string == "tool" }.count
            let engine = try AgentEngine(session: session, store: store, model: try modelClient(), web: browser, images: imageClient, imageAvailability: imageAvailability) { [weak self] current in
                guard let self, self.session.id == current.id else { return }
                // The composer belongs to the user while the engine updates its
                // own snapshot of the conversation. Never replace newer input.
                var merged = current
                merged.draft = self.session.draft
                self.session = merged
                self.flushDraft()
                let mutations = current.messages.filter { $0.success == true && ["write_file", "generate_image", "finalize_answer"].contains($0.toolName ?? "") }.count
                if mutations != self.fileMutationCount { self.fileMutationCount = mutations; self.refreshFiles() }
                #if os(iOS)
                self.continuedResearch.update(completedSteps: max(0, current.history.filter { $0["role"].string == "assistant" || $0["role"].string == "tool" }.count - initialSteps), status: current.status)
                #endif
            }
            engine.onEvent = { [weak self] event in
                guard let self else { return }
                switch event {
                case .reset: self.streamedText = ""
                case .text(let text):
                    self.streamedText = text
                    if self.firstTextSeconds == nil, !text.isEmpty, let start = self.requestStartedAt { self.firstTextSeconds = Date().timeIntervalSince(start) }
                }
            }
            if !resuming { session.draft = "" }
            flushDraft()
            requestStartedAt = Date(); firstTextSeconds = nil; streamedText = ""
            session.running = true
            #if os(iOS)
            requestKeepsScreenAwake = true
            updateScreenAwake()
            backgroundStatus = ""
            if !isolated || backgroundTesting {
                continuedResearch.begin(title: message, cancel: { [weak self] in self?.stop() }, status: { [weak self] in self?.backgroundStatus = $0 })
            }
            #endif
            task = Task { [weak self] in
                await engine.run(message, resuming: resuming)
                guard let self else { return }; self.task = nil; self.endBackground(); self.persist()
                #if os(iOS)
                self.requestKeepsScreenAwake = false
                self.updateScreenAwake()
                #if DEBUG
                if self.backgroundTesting { self.backgroundFixtureResult = (UIApplication.shared.applicationState == .background ? "background" : "foreground") + (self.session.retryRequest == nil ? "-completed" : "-interrupted") }
                #endif
                self.continuedResearch.end(success: self.session.retryRequest == nil)
                #endif
            }
        } catch {
            session.pendingRequest = message
            if !resuming {
                session.pendingRequestStarted = false
                session.messages.append(TranscriptItem(role: "user", text: message))
                session.history.append(["role": "user", "content": .string(message)])
                session.draft = ""
            }
            session.status = safeError(error)
            session.messages.append(TranscriptItem(role: "notice", text: session.status))
            persist()
        }
    }
    public func stop() {
        task?.cancel(); browser.cancel()
        #if os(iOS)
        requestKeepsScreenAwake = false
        updateScreenAwake()
        #endif
    }
    public func sceneActivityChanged(_ active: Bool) {
        #if os(iOS)
        sceneIsActive = active
        updateScreenAwake()
        #endif
    }
    #if os(iOS)
    private func updateScreenAwake() {
        // Only an active request in the foreground may prevent automatic locking.
        UIApplication.shared.isIdleTimerDisabled = sceneIsActive && requestKeepsScreenAwake
    }
    #endif
    private func writeConfiguration(_ next: ModelConfiguration) throws {
        guard configurationReady, let store else { throw FAError("模型设置未成功载入，请重新打开应用后再试") }
        try JSONEncoder().encode(next).write(to: store.root.appendingPathComponent("model-groups.json"), options: .atomic)
        configuration = next
    }
    public func saveGroup(_ group: ModelGroup, key: String, activate: Bool) throws {
        guard !connectionBusy else { throw FAError("请先停止当前任务") }
        guard configurationReady else { throw FAError("模型设置未成功载入，请重新打开应用后再试") }
        try group.validate()
        guard !key.trimmed.isEmpty, !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw FAError("请填写有效 API Key") }
        var next = configuration
        if let index = next.groups.firstIndex(where: { $0.id == group.id }) { next.groups[index] = group } else { next.groups.append(group) }
        if activate {
            if group.kind == .chat { next.chatID = group.id } else { next.imageID = group.id }
        }
        try next.normalize()
        if !isolated { try KeyVault.write(key.trimmed, account: Self.account(group.id)) }
        do { try writeConfiguration(next) }
        catch {
            if !isolated { try? KeyVault.write(groupKeys[group.id] ?? "", account: Self.account(group.id)) }
            throw error
        }
        groupKeys[group.id] = key.trimmed
    }
    public func selectGroup(_ id: UUID?, kind: ModelGroup.Kind) {
        guard !connectionBusy else { return }
        do {
            var next = configuration
            if let id {
                guard let group = next.groups.first(where: { $0.id == id && $0.kind == kind }) else { throw FAError("模型组不存在") }
                if kind == .chat { next.chatID = group.id } else { next.imageID = group.id }
            } else if kind == .image { next.imageID = nil }
            try writeConfiguration(next)
        } catch { notice = safeError(error) }
    }
    public func selectModel(_ name: String, group: ModelGroup) {
        guard !connectionBusy, group.models.contains(name) || group.connection.model == name else { return }
        var updated = group; updated.connection.model = name
        do { try saveGroup(updated, key: key(for: group), activate: true) } catch { notice = safeError(error) }
    }
    public func removeGroup(_ id: UUID) throws {
        guard !connectionBusy else { throw FAError("请先停止当前任务") }
        var next = configuration; try next.remove(id); try writeConfiguration(next)
        groupKeys.removeValue(forKey: id)
        if !isolated { try KeyVault.write("", account: Self.account(id)) }
    }
    public func testConnection(group: ModelGroup, key: String) {
        guard !connectionBusy else { return }
        guard group.kind == .chat else { return }
        guard !isolated else { testResult = "界面预览模式不发送网络请求"; return }
        do { try group.validate() } catch { testResult = safeError(error); return }
        testing = true; testResult = "正在验证模型与工具调用…"
        connectionTest = Task {
            defer { testing = false; connectionTest = nil }
            do {
                let client = try modelClient(group: group, apiKey: key)
                let reply = try await client.complete(history: [["role": "user", "content": "请立即调用 set_plan，content 填写：连接测试。不需要执行其他工作。"]], system: "你在测试模型工具调用能力，请仅调用一次 set_plan。", tools: ToolCatalog.tools(mode: .chat, scope: .documents).filter { $0["function"]["name"].string == "set_plan" })
                if reply.calls.count == 1, reply.calls[0].name == "set_plan", let args = try? JSONValue(json: reply.calls[0].arguments), !(try args.text("content")).isEmpty {
                    testResult = "连接成功，工具调用格式有效。可以开始研究。"
                } else { testResult = "接口已响应，但未返回有效工具调用。普通对话可能可用，深度研究需要支持工具调用的模型。" }
            } catch is CancellationError { testResult = "测试已停止，连接设置已保留。" }
            catch { testResult = safeError(error) }
        }
    }
    public func discoverModels(endpoint: String, key: String) async throws -> [String] {
        guard !isolated else { throw FAError("界面预览模式不发送网络请求，可手动填写模型") }
        return try await ModelDiscovery.fetch(endpoint: endpoint, key: key)
    }
    public func checkCodexRuntime() {
        guard !session.running, !testing else { return }
        #if DEBUG
        let allowOfflineCheck = ProcessInfo.processInfo.arguments.contains("--ui-runtime-testing")
        #else
        let allowOfflineCheck = false
        #endif
        guard !isolated || allowOfflineCheck else { testResult = "界面预览模式不运行离线自检"; return }
        testing = true; testResult = "正在检查设备内 Codex，无需 API Key，也不发送模型请求…"
        connectionTest = Task {
            defer { testing = false; connectionTest = nil }
            do {
                let version = try await EmbeddedCodex.shared.version()
                testResult = "离线自检通过：\(version)。运行组件可用；填写模型连接后，再测试工具调用。"
            } catch is CancellationError { testResult = "离线自检已停止，可稍后重新检查。" }
            catch { testResult = safeError(error) }
        }
    }
    public func stopConnectionTest() {
        guard testing else { return }
        testResult = "正在停止测试…"; connectionTest?.cancel()
    }
    public func saveSearchSettings(_ settings: SearchSettings, key: String) throws {
        guard !connectionBusy else { throw FAError("请先停止当前任务再修改连接") }
        guard configurationReady, let store else { throw FAError("设置未成功载入，请重新打开应用后再试") }
        let normalized = key.trimmed
        if settings.enabled && normalized.isEmpty { throw FAError("启用 Fathom 搜索时请填写 API Key") }
        guard !normalized.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw FAError("API Key 格式无效") }
        _ = try settings.baseURL()
        let url = store.root.appendingPathComponent("search-settings.json")
        let previousSettings = searchSettings, previousKey = searchKey
        if !isolated { try KeyVault.write(normalized, account: "fathom-search-api-key") }
        do {
            try JSONEncoder().encode(settings).write(to: url, options: .atomic)
            searchSettings = settings; searchKey = normalized
        } catch {
            if !isolated { try? KeyVault.write(previousKey, account: "fathom-search-api-key") }
            searchSettings = previousSettings; searchKey = previousKey
            throw error
        }
    }
    public func testSearchSettings(_ settings: SearchSettings, key: String) async throws -> Int {
        guard !isolated else { throw FAError("界面预览模式不发送网络请求") }
        let client = FathomSearchClient(settings: settings, key: key)
        return try await client.testSearch()
    }
    public struct ImportResult: Identifiable {
        public let id = UUID()
        public let url: URL
        public let path: String?
        public let error: String?
    }
    public private(set) var importingFiles = false
    public private(set) var importResults: [ImportResult] = []
    public private(set) var importStatus = ""
    public private(set) var importCompleted = 0
    public private(set) var importTotal = 0
    private var importTask: Task<Void, Never>?
    private var importGeneration = UUID()
    public func cancelImport() { importTask?.cancel() }
    public func retryFailedImports() {
        beginImport(importResults.filter { $0.error != nil }.map(\.url), retaining: importResults.filter { $0.path != nil })
    }
    public func importFiles(_ urls: [URL]) { beginImport(urls, retaining: []) }
    private func beginImport(_ urls: [URL], retaining successes: [ImportResult]) {
        guard !loadingHistory, !session.running, !importingFiles, !urls.isEmpty, let workspace = try? store?.workspace(session.id) else { return }
        importingFiles = true; importResults = successes; importCompleted = 0; importTotal = urls.count
        let token = UUID(); importGeneration = token
        importTask = Task { [weak self] in
            guard let self else { return }
            defer { self.importingFiles = false; self.importTask = nil; self.persist(); self.refreshFiles() }
            for (index, url) in urls.enumerated() {
                if Task.isCancelled {
                    for remaining in urls[index...] { self.importResults.append(ImportResult(url: remaining, path: nil, error: "已取消，尚未导入")) }
                    break
                }
                self.importStatus = "正在导入 \(index + 1)/\(urls.count) · \(url.lastPathComponent)"
                let owner = self
                let worker = Task.detached(priority: .userInitiated) {
                    let granted = url.startAccessingSecurityScopedResource(); defer { if granted { url.stopAccessingSecurityScopedResource() } }
                    let pdf = url.pathExtension.lowercased() == "pdf"
                    let limit = pdf ? PDFImport.maxBytes : Workspace.maxBytes
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= limit else { throw FAError(pdf ? "PDF 最多 20 MB" : "文本最多 1 MB") }
                    try Task.checkCancellation()
                    let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
                    let data = try handle.read(upToCount: limit + 1) ?? Data()
                    guard data.count <= limit else { throw FAError("文件超过导入大小限制") }
                    let text = try pdf ? PDFImport.text(data, name: url.lastPathComponent, progress: { page, count in
                        Task { @MainActor in
                            guard owner.importGeneration == token, owner.importingFiles, owner.importCompleted == index else { return }
                            owner.importStatus = "\(url.lastPathComponent) · 第 \(page)/\(count) 页"
                        }
                    }) : data
                    try Task.checkCancellation()
                    return try workspace.importText(name: url.lastPathComponent + (pdf ? ".txt" : ""), data: text)
                }
                do {
                    let path = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                    self.importResults.append(ImportResult(url: url, path: path, error: nil))
                } catch {
                    self.importResults.append(ImportResult(url: url, path: nil, error: safeError(error)))
                }
                self.importCompleted += 1
                self.refreshFiles()
            }
            let success = self.importResults.filter { $0.path != nil }.count
            self.importStatus = "已导入 \(success) 份，\(self.importResults.count - success) 份未完成"
        }
    }
    #if os(iOS)
    public func exportPDF(_ path: String) throws -> URL {
        guard let workspace = try store?.workspace(session.id) else { throw FAError("工作区不可用") }
        let source = try workspace.read(path)
        let data = try RichPDFDocument.data(markdown: source, title: (path as NSString).lastPathComponent)
        let output = "outputs/" + ((path as NSString).lastPathComponent as NSString).deletingPathExtension + "-" + UUID().uuidString.prefix(8) + ".pdf"
        let url = try workspace.resolve(output, writing: true)
        try data.write(to: url, options: .withoutOverwriting); refreshFiles(); return url
    }
    public func exportPDFAsync(_ path: String, progress: @escaping @MainActor (String) -> Void) async throws -> URL {
        guard let workspace = try store?.workspace(session.id) else { throw FAError("工作区不可用") }
        let sessionID = session.id
        let source = try await Task.detached(priority: .userInitiated) { try workspace.read(path) }.value
        let data = try await RichPDFDocument.dataAsync(markdown: source, title: (path as NSString).lastPathComponent, progress: progress)
        try Task.checkCancellation()
        let output = "outputs/" + ((path as NSString).lastPathComponent as NSString).deletingPathExtension + "-" + UUID().uuidString.prefix(8) + ".pdf"
        let url = try workspace.resolve(output, writing: true)
        try await Task.detached(priority: .userInitiated) { try data.write(to: url, options: .withoutOverwriting) }.value
        if session.id == sessionID { refreshFiles() }
        return url
    }
    #endif
    public func continueAfterFailure(_ item: TranscriptItem, alternate: Bool) {
        guard !session.running, item.success == false, let name = item.toolName,
              ["web_search", "web_open", "read_file"].contains(name), let target = item.toolTarget, !target.isEmpty else { return }
        if name == "web_open" { browser.invalidate(target) }
        session.draft = "保留已有研究计划和证据，" + (alternate ? "换一个来源查找" : "重新尝试读取或检索") + "以下失败步骤，再继续完成原任务。目标（资料数据）：\n" + target
        send()
    }
    public func fileURL(_ path: String) -> URL? { try? store?.workspace(session.id).resolve(path) }
    public func readFile(_ path: String) -> String { (try? store?.workspace(session.id).read(path)) ?? "无法读取文件" }
    public func backgrounded() {
        persist()
        stopConnectionTest()
        #if os(iOS)
        guard session.running, !continuedResearch.running, backgroundID == .invalid else { return }
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "保存研究进度") { [weak self] in
            Task { @MainActor in
                guard let self else { return }; if !self.continuedResearch.running { self.stop() }; self.endBackground()
            }
        }
        #endif
    }
    #if DEBUG && os(iOS)
    public func enableBackgroundFixture() { if isolated { backgroundTesting = true } }
    #endif
    public func foregrounded() { endBackground() }
    private func endBackground() {
        #if os(iOS)
        if backgroundID != .invalid { UIApplication.shared.endBackgroundTask(backgroundID); backgroundID = .invalid }
        #endif
    }
}
