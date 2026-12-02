import Foundation
import FrontierCore

@MainActor final class Checks {
    var count = 0
    func expect(_ value: @autoclosure () throws -> Bool, _ title: String) throws {
        guard try value() else { throw FAError("验证失败：" + title) }; count += 1
    }
    func rejects(_ title: String, _ action: () throws -> Void) throws {
        do { try action() } catch { count += 1; return }; throw FAError("应该拒绝：" + title)
    }
}
@MainActor final class ScriptedModel: ModelServing {
    var replies: [ModelReply]; var histories: [[JSONValue]] = []; var systems: [String] = []; var delay = false
    init(_ replies: [ModelReply]) { self.replies = replies }
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        histories.append(history); systems.append(system)
        if delay { try await Task.sleep(for: .seconds(30)) }
        guard !replies.isEmpty else { throw FAError("测试脚本耗尽") }; return replies.removeFirst()
    }
}
@MainActor final class FixtureWeb: WebReading {
    var searchCount = 0; var openCount = 0
    let body = "This is a verified source passage with enough continuous characters for evidence. Additional factual details are available here."
    func search(_ query: String) async throws -> JSONValue { searchCount += 1; return ["results": [["url": "https://one.example/article", "title": "Source"]]] }
    func open(_ url: String, offset: Int) async throws -> JSONValue { openCount += 1; return try Workspace.page(body, url: url, title: "Fixture source", offset: offset) }
    func cancel() {}
}
func response(_ name: String, _ args: JSONValue, id: String = UUID().uuidString) throws -> ModelReply { ModelReply(calls: [ToolCall(id: id, name: name, arguments: try args.json())]) }
let passage = "This is a verified source passage with enough continuous characters for evidence."
@MainActor func main() async throws {
    let t = Checks(); let root = FileManager.default.temporaryDirectory.appendingPathComponent("FA-iOS-checks-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try SessionStore(root: root); let ws = try store.workspace(UUID())
    try t.expect(ModelCodec.text(.null).isEmpty, "null 不显示为文字")
    try t.expect(ModelCodec.text([ ["type": "text", "text": "hello"], ["type": "image", "url": "ignored"] ]) == "hello", "数组文本提取")
    let raw: JSONValue = ["choices": [["finish_reason": "tool_calls", "message": ["role": "assistant", "content": .null, "reasoning_content": "private reasoning", "tool_calls": [["id": "call1", "type": "function", "function": ["name": "list_files", "arguments": "{}"]]]]]]]
    let decoded = try ModelCodec.reply(raw, transport: .chatCompletions)
    try t.expect(decoded.text.isEmpty && decoded.calls.count == 1, "空内容仍执行工具")
    try t.expect(decoded.message["reasoning_content"].string == "private reasoning", "保留下一轮所需推理字段")
    var bad = raw; bad["choices"] = [["finish_reason": "length", "message": ["content": "cut off"]]]
    try t.rejects("截断回复不可执行") { _ = try ModelCodec.reply(bad, transport: .chatCompletions) }
    try t.rejects("空响应") { _ = try ModelCodec.reply([:], transport: .chatCompletions) }
    let responses: JSONValue = ["status": "completed", "output": [["type": "reasoning", "id": "rs1", "encrypted_content": "opaque"], ["type": "function_call", "id": "fc1", "call_id": "c1", "name": "list_files", "arguments": "{}"]]]
    let r = try ModelCodec.reply(responses, transport: .responses)
    var settings = ConnectionSettings(); settings.transport = .responses; settings.model = "fixture-chat"
    let encoded = try ModelCodec.request(settings: settings, history: [r.message, ["role": "tool", "tool_call_id": "c1", "content": "[]"]], system: "test", tools: ToolCatalog.tools(mode: .chat, scope: .documents))
    try t.expect(encoded["input"].array.count == 3, "Responses 保留推理和调用输出")
    try t.expect(encoded["input"].array[2]["call_id"].string == "c1", "Responses call_id 对应")
    try t.expect(encoded["tools"].array.first?["name"].string == "list_files", "Responses 工具展开")
    try t.expect(encoded["store"] == false, "请求不储存服务端响应")
    settings.effort = "xhigh"
    try t.expect(ModelCodec.request(settings: settings, history: [], system: "", tools: [])["reasoning"]["effort"] == "xhigh", "Responses 传递极高推理强度")
    settings.transport = .chatCompletions
    try t.expect(ModelCodec.request(settings: settings, history: [], system: "", tools: [])["reasoning_effort"] == "xhigh", "Chat Completions 传递极高推理强度")
    try t.rejects("Responses incomplete") { _ = try ModelCodec.reply(["status": "incomplete"], transport: .responses) }
    try t.expect(Endpoint.model("https://models.example/v1/responses/", transport: .chatCompletions).absoluteString == "https://models.example/v1/chat/completions", "接口路径转换")
    for url in ["http://a.example", "https://u:password@a.example", "https://a.example?key=x"] { try t.rejects("非法模型地址") { _ = try Endpoint.model(url, transport: .responses) } }
    for url in ["file:///tmp/a", "http://one.example", "https://127.0.0.1", "https://[::1]", "https://localhost", "https://something.local"] { try t.rejects("非法网页地址") { _ = try Endpoint.web(url) } }
    try t.expect(Endpoint.canonical("https://one.example/a/#x") == "https://one.example/a", "来源地址规范化")
    for path in ["inputs/../secret", "/etc/passwd", "outputs//a", "inputs/./a", "outputs/../../a", "inputs\\a"] { try t.rejects("路径越界 \(path)") { _ = try ws.resolve(path) } }
    try t.rejects("生成文件不得覆盖导入区") { _ = try ws.write("inputs/a.txt", content: "test") }
    try t.rejects("二进制不得伪装文本") { _ = try Workspace.decodeText(Data([0, 1, 2])) }
    try t.rejects("PDF 需转文本") { _ = try Workspace.decodeText(Data("%PDF-1.7 file".utf8)) }
    try t.rejects("文件大小限制") { _ = try Workspace.decodeText(Data(repeating: 65, count: Workspace.maxBytes + 1)) }
    let imported = try ws.importText(name: "资料.txt", data: Data((passage + "\n" + String(repeating: "👩🏽‍💻汉字", count: 9000)).utf8))
    let page = try ws.readPage(imported)
    try t.expect(page["next_offset"].int > 0, "长文本分页")
    let page2 = try ws.readPage(imported, offset: page["next_offset"].int)
    let prefix = page["text"].string + page2["text"].string
    try t.expect(try ws.read(imported).hasPrefix(prefix), "Unicode 分页无丢字或截断")
    let evidencePath = "outputs/research-size-check-r1/evidence.json"
    let evidenceURL = try ws.resolve(evidencePath, writing: true)
    try FileManager.default.createDirectory(at: evidenceURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(String(repeating: "汉", count: 400_000).utf8).write(to: evidenceURL)
    try t.expect(try ws.read(evidencePath).count == 400_000, "生成证据包允许超过输入的 1 MB 上限")
    try FileManager.default.removeItem(at: evidenceURL.deletingLastPathComponent())
    let hits = try ws.search(query: "source passage")
    try t.expect(hits["matches"].array.count == 1, "文件检索匹配")
    try t.expect(hits["matches"].array[0]["path"].string == imported, "检索路径")
    try t.rejects("非法分页位置") { _ = try ws.readPage(imported, offset: -1) }
    _ = try ws.write("outputs/note.md", content: "hello")
    try t.rejects("禁止覆盖文件") { _ = try ws.write("outputs/note.md", content: "again") }
    let external = root.appendingPathComponent("external"); try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: ws.root.appendingPathComponent("outputs/link"), withDestinationURL: external)
    try t.rejects("符号链接越界") { _ = try ws.write("outputs/link/secret.txt", content: "no") }
    try t.expect(!(try ws.list()).contains { $0.path.contains("link") }, "列表跳过符号链接")

    var notebook = ResearchNotebook(goal: "Research", scope: .documents)
    try t.rejects("先计划再阅读") { try notebook.beforeRead("read_file", args: ["path": .string(imported)]) }
    _ = try notebook.plan(["questions": ["What is stated?"]])
    try t.rejects("资料模式禁止网页") { try notebook.beforeRead("web_search", args: ["query": "test"]) }
    try notebook.beforeRead("read_file", args: ["path": .string(imported)])
    let observed = try notebook.observed("read_file", args: ["path": .string(imported)], result: page)
    try t.expect(observed["source_id"].string == "S1", "实际阅读分配来源号")
    try t.rejects("捏造摘录") { _ = try notebook.record(["question_id": "Q1", "source_id": "S1", "finding": "false", "quote": "This quotation does not actually occur in the source."]) }
    try t.rejects("未读取来源") { _ = try notebook.record(["question_id": "Q1", "source_id": "S99", "finding": "false", "quote": .string(passage)]) }
    _ = try notebook.record(["question_id": "Q1", "source_id": "S1", "finding": "The original text contains a verifiable passage.", "quote": .string(passage)])
    try t.expect(notebook.gaps().isEmpty, "资料研究证据覆盖")
    try t.rejects("已有证据不能重建计划") { _ = try notebook.plan(["questions": ["Replace?"]]) }
    try t.rejects("未复核不能完成") { _ = try notebook.finish(["content": "Result [S1]"], workspace: ws) }
    _ = try notebook.assess(["status": "ready", "assessment": "The quote supports the stated finding.", "limitations": "Only the imported text was checked."])
    try t.rejects("未验证引用") { _ = try notebook.finish(["content": "Result [S99]"], workspace: ws) }
    try t.rejects("报告漏引用") { _ = try notebook.finish(["content": "Result without citation"], workspace: ws) }
    try t.rejects("报告捏造地址") { _ = try notebook.finish(["content": "Result [S1] https://fabricated.example/a"], workspace: ws) }
    _ = try notebook.finish(["content": "# Findings\n\nVerified finding [S1]."], workspace: ws)
    try t.expect(notebook.done && notebook.report.contains("仅依据导入资料"), "报告完成并注明资料范围")
    try t.expect((try ws.read(notebook.reportPath)).contains("[S1]"), "报告已保存")
    let saved = try JSONDecoder().decode(ResearchNotebook.self, from: Data(contentsOf: ws.resolve(notebook.evidencePath)))
    try t.expect(saved.notes.count == 1 && saved.sources[0].text == page["text"].string, "证据快照包含原文")
    let oldPath = notebook.reportPath
    notebook.continueWith("Add a follow-up")
    try t.expect(notebook.revision == 2 && notebook.notes.count == 1 && !notebook.done && notebook.review == nil, "继续研究保留证据并使复核过期")
    try t.expect(notebook.revisions == [oldPath], "旧版本报告保留")
    _ = try notebook.plan(["questions": ["What else?"]], extend: true)
    try t.rejects("新问题缺证据不能 ready") { _ = try notebook.assess(["status": "ready", "assessment": "Ready", "limitations": ""]) }
    _ = try notebook.record(["question_id": "Q2", "source_id": "S1", "finding": "The same passage also answers the follow-up.", "quote": .string(passage)])
    _ = try notebook.assess(["status": "ready", "assessment": "Both questions are supported.", "limitations": "Imported text only."])
    _ = try notebook.finish(["content": "Both findings are grounded [S1]."], workspace: ws)
    try t.expect(notebook.reportPath != oldPath && FileManager.default.fileExists(atPath: try ws.resolve(oldPath).path), "继续研究另存版本")

    var webbook = ResearchNotebook(goal: "Research web", scope: .web)
    _ = try webbook.plan(["questions": ["A question"]])
    try t.rejects("无尝试不许受限报告") { _ = try webbook.assess(["status": "limited", "assessment": "Blocked", "limitations": "The network sources could not be read."]) }
    for query in ["first angle", "second angle"] { try webbook.beforeRead("web_search", args: ["query": .string(query)]); _ = try webbook.observed("web_search", args: ["query": .string(query)], result: ["results": []]) }
    try t.expect(webbook.sources.isEmpty && webbook.queries.count == 2, "搜索片段不算来源")
    for (index, host) in ["one.example", "two.example"].enumerated() {
        let args: JSONValue = ["url": .string("https://\(host)/article")]
        try webbook.beforeRead("web_open", args: args)
        _ = try webbook.observed("web_open", args: args, result: Workspace.page(passage, url: args["url"].string, title: host, offset: 0))
        _ = try webbook.record(["question_id": "Q1", "source_id": .string("S\(index + 1)"), "finding": .string("Verified claim \(index)"), "quote": .string(passage)])
    }
    try t.expect(webbook.gaps().isEmpty, "联网研究跨站证据满足")
    _ = try webbook.assess(["status": "ready", "assessment": "Two sites checked; assess underlying independence separately.", "limitations": "No additional limitations."])
    try t.rejects("报告必须引用跨站证据") { _ = try webbook.finish(["content": "Only one [S1]"], workspace: ws) }
    _ = try webbook.finish(["content": "Verified comparison [S1] [S2]."], workspace: ws)
    try t.expect(webbook.done, "联网研究生成报告")
    var limited = ResearchNotebook(goal: "Unavailable", scope: .web)
    _ = try limited.plan(["questions": ["Cannot verify"]])
    for _ in 0..<2 { try limited.beforeRead("web_search", args: ["query": "blocked"]) }
    try t.rejects("重复检索上限") { try limited.beforeRead("web_search", args: ["query": "blocked"]) }
    _ = try limited.assess(["status": "limited", "assessment": "No source could be retrieved.", "limitations": "Two network attempts failed so the claim remains unresolved."])
    _ = try limited.finish(["content": "The question remains unresolved; no factual conclusion is possible."], workspace: ws)
    try t.expect(limited.report.contains("资料受限") && limited.phase == "limited", "受限报告显式标记缺口")

    var session = ResearchSession(); session.scope = .documents
    let work = try store.workspace(session.id); _ = try work.importText(name: "source.txt", data: Data(passage.utf8))
    let script = try ScriptedModel([
        response("research_plan", ["questions": ["What does the source say?"]]),
        response("read_file", ["path": "inputs/source.txt"]),
        response("record_evidence", ["question_id": "Q1", "source_id": "S1", "finding": "The passage supports the finding.", "quote": .string(passage)]),
        response("review_research", ["status": "ready", "assessment": "The document covers the question with an exact quote.", "limitations": "No web verification."]),
        response("finalize_answer", ["content": "# Conclusion\n\nThe source supports the finding [S1]."])
    ])
    let web = FixtureWeb(); let engine = try AgentEngine(session: session, store: store, model: script, web: web)
    await engine.run("Research this document")
    try t.expect(engine.session.notebook?.done == true && engine.session.messages.last?.role == "report", "完整工具研究流程实际运行")
    try t.expect(web.searchCount == 0 && web.openCount == 0, "资料模式没有网络调用")
    try t.expect(engine.session.messages.filter { $0.role == "tool" }.count == 5, "展示五个真实研究步骤")
    try t.expect(!engine.session.messages.contains { $0.text == "null" || $0.detail == "null" }, "研究过程不显示 null")
    let loaded = try store.load(session.id)
    try t.expect(loaded.notebook?.done == true && !loaded.running, "会话持久化")
    var ordinary = ResearchSession(); ordinary.mode = .research
    let plain = ScriptedModel(Array(repeating: ModelReply(text: "Here is a normal summary"), count: 3))
    let ordinaryEngine = try AgentEngine(session: ordinary, store: store, model: plain, web: web)
    await ordinaryEngine.run("Research deeply")
    try t.expect(ordinaryEngine.session.notebook?.done == false && ordinaryEngine.session.status.contains("三轮"), "普通对话不可冒充深度研究")
    var chat = ResearchSession(); chat.mode = .chat
    let chatEngine = try AgentEngine(session: chat, store: store, model: ScriptedModel([ModelReply(text: "Hello")]), web: web)
    await chatEngine.run("Hi")
    try t.expect(chatEngine.session.messages.last?.text == "Hello" && !chatEngine.session.running, "普通对话可正常结束")
    let slow = ScriptedModel([]); slow.delay = true
    let cancellable = try AgentEngine(session: ResearchSession(), store: store, model: slow, web: web)
    let job = Task { await cancellable.run("Cancel this") }
    try await Task.sleep(for: .milliseconds(50)); job.cancel(); await job.value
    try t.expect(!cancellable.session.running && cancellable.session.status.contains("停止"), "取消请求保留进度")
    var interrupted = engine.session; interrupted.running = true; try store.save(interrupted)
    try t.expect(!(try store.load(interrupted.id)).running, "恢复中断运行状态")
    var history: [JSONValue] = []
    for i in 0..<20 { history.append(["role": "assistant", "content": "", "tool_calls": [["id": .string("c\(i)")]]]); history.append(["role": "tool", "tool_call_id": .string("c\(i)"), "content": .string(String(repeating: "a", count: 1000))]) }
    let trimmed = AgentEngine.trimHistory(history, budget: 3000)
    try t.expect(trimmed.count % 2 == 0 && trimmed.first?["role"].string == "assistant", "历史裁剪不拆散工具组")
    for i in stride(from: 0, to: trimmed.count, by: 2) { try t.expect(trimmed[i]["tool_calls"].array[0]["id"] == trimmed[i + 1]["tool_call_id"], "工具 ID 仍匹配") }
    try await providerChecks(t, store: store)
    try await retryChecks(t, store: store)
    try await networkRecoveryChecks(t, store: store)
    try await webChatChecks(t, store: store)
    try await streamingHTTPChecks(t)
    try await optimizationChecks(t, root: root)
    try exampleChecks(t)
    try deletionChecks(t, root: store.root)
    print("PASS: \(t.count) native core checks; no external model calls or credentials used.")
}
do { try await main() } catch { print("FAIL: \(error.localizedDescription)"); exit(1) }
