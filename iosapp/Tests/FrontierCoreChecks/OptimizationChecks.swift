import Foundation
import FrontierCore

@MainActor func optimizationChecks(_ t: Checks, root: URL) async throws {
    let store = try SessionStore(root: root.appendingPathComponent("optimization"))
    var session = ResearchSession(); session.mode = .chat; session.pendingRequest = "恢复"; session.pendingRequestStarted = true
    session.history = [["role": "user", "content": "恢复"]]; session.messages = [TranscriptItem(role: "user", text: "恢复")]
    let first = ToolCall(id: "written", name: "write_file", arguments: try JSONValue.object(["path": " outputs/result.txt ", "content": "retained\n"]).json())
    let second = ToolCall(id: "planned", name: "set_plan", arguments: "{\"content\":\"继续原计划\"}")
    session.pendingTools = PendingToolGroup(reply: ModelReply(calls: [first, second]))
    session.pendingTools?.entries[0].started = true; session.pendingTools?.entries[0].fileExisted = false
    _ = try store.workspace(session.id).write("outputs/result.txt", content: "retained")
    session.running = true; try store.save(session)
    let model = ScriptedModel([ModelReply(text: "完成")])
    let resumed = try AgentEngine(session: store.load(session.id), store: store, model: model, web: FixtureWeb())
    await resumed.run("恢复", resuming: true)
    try t.expect(resumed.session.pendingTools == nil && resumed.session.plan == "继续原计划", "恢复先结算待处理工具组")
    try t.expect(model.histories[0].filter { $0["role"].string == "tool" }.count == 2, "恢复模型可见完整工具组结果")
    try t.expect(resumed.session.messages.first(where: { $0.toolName == "write_file" })?.success == true, "写入后未检查点可核对内容恢复")
    try t.expect(store.workspace(session.id).read("outputs/result.txt") == "retained", "恢复不覆盖文件")
    session.id = UUID(); session.pendingTools?.entries[0].result = "已完成"
    let completed = try AgentEngine(session: session, store: store, model: ScriptedModel([ModelReply(text: "完成")]), web: FixtureWeb())
    await completed.run("恢复", resuming: true)
    try t.expect(!FileManager.default.fileExists(atPath: store.workspace(session.id).root.appendingPathComponent("outputs/result.txt").path), "已确认成功工具不会重跑")
    var uncertain = ResearchSession(); uncertain.mode = .chat; uncertain.pendingRequest = "画图"; uncertain.pendingRequestStarted = true
    let image = ToolCall(id: "image", name: "generate_image", arguments: "{\"prompt\":\"fixture\"}")
    uncertain.pendingTools = PendingToolGroup(reply: ModelReply(calls: [image])); uncertain.pendingTools?.entries[0].started = true
    let uncertainEngine = try AgentEngine(session: uncertain, store: store, model: ScriptedModel([ModelReply(text: "请核对")]), web: FixtureWeb())
    await uncertainEngine.run("画图", resuming: true)
    try t.expect(uncertainEngine.session.uncertainImageRequest == true && uncertainEngine.session.messages.contains { $0.detail?.contains("结果待确认") == true }, "不确定生图明确标记且不自动重发")

    let missing = try response("read_file", ["path": "inputs/missing.txt"])
    var chat = ResearchSession(); chat.mode = .chat
    let missingModel = ScriptedModel([missing, ModelReply(text: "找不到该文件")])
    let missingEngine = try AgentEngine(session: chat, store: store, model: missingModel, web: FixtureWeb())
    await missingEngine.run("读文件")
    try t.expect(missingEngine.session.pendingTools == nil && missingModel.histories.last?.last?["role"].string == "tool" && missingEngine.session.messages.contains { $0.toolName == "read_file" && $0.success == false }, "缺失文件作为工具错误反馈给模型")

    let cancelSession = chat
    var running: Task<Void, Never>?
    let cancelEngine = try AgentEngine(session: cancelSession, store: store, model: ScriptedModel([ModelReply(calls: [first])]), web: FixtureWeb()) { snapshot in
        if snapshot.pendingTools?.entries.first?.started == true { running?.cancel() }
    }
    running = Task { await cancelEngine.run("取消写入") }
    await running?.value
    try t.expect(cancelEngine.session.pendingTools?.entries.first?.started == false && !FileManager.default.fileExists(atPath: store.workspace(cancelSession.id).root.appendingPathComponent("outputs/result.txt").path), "意图保存期间停止不会派发副作用")

    let faultRoot = root.appendingPathComponent("index-failure")
    let faultStore = try SessionStore(root: faultRoot)
    // A directory at the cache path makes atomic replacement fail, but the session remains writable.
    let cachePath = faultRoot.appendingPathComponent("session-index.json")
    try FileManager.default.createDirectory(at: cachePath, withIntermediateDirectories: false)
    try Data([0]).write(to: cachePath.appendingPathComponent("occupied"))
    var fault = ResearchSession(); fault.mode = .chat
    let faultEngine = try AgentEngine(session: fault, store: faultStore, model: ScriptedModel([ModelReply(calls: [first]), ModelReply(text: "完成")]), web: FixtureWeb())
    await faultEngine.run("索引写入失败")
    try t.expect(faultEngine.session.pendingTools == nil && faultEngine.session.history.filter { $0["role"].string == "tool" }.count == 1 && faultStore.workspace(fault.id).read("outputs/result.txt") == "retained", "索引写失败不撤销已提交的工具结果")
    try FileManager.default.removeItem(at: cachePath)
    let restart = try SessionStore(root: faultRoot)
    try t.expect(restart.summaries().contains { $0.id == fault.id } && restart.load(fault.id).retryRequest == nil, "重启按脏标记重建索引并保留完成状态")

    var indexed = ResearchSession(); indexed.title = "索引标题"; try store.save(indexed)
    try store.saveDraft("最新草稿", id: indexed.id)
    indexed.draft = "过期引擎草稿"; try await store.saveAsync(indexed)
    try t.expect(store.load(indexed.id).draft == "最新草稿", "引擎保存不会覆盖独立草稿")
    let current = try store.summaries()
    try t.expect(current.contains { $0.id == indexed.id && $0.title == "索引标题" }, "摘要索引更新")
    let fresh = try SessionStore(root: store.root)
    try t.expect(fresh.summaries().count == current.count, "重启从摘要索引读取")
    try store.delete(indexed.id); try await store.saveAsync(indexed); try store.saveDraft("不要复活", id: indexed.id)
    try t.expect(!store.summaries().contains { $0.id == indexed.id }, "删除后的排队保存不会复活会话")
    let migration = root.appendingPathComponent("index-migration")
    let legacy = try SessionStore(root: migration)
    var old = ResearchSession(); old.title = "旧会话"
    try JSONEncoder().encode(old).write(to: migration.appendingPathComponent("sessions/" + old.id.uuidString + ".json"))
    let corrupt = migration.appendingPathComponent("sessions/bad.json")
    try Data("broken".utf8).write(to: corrupt)
    let migrated = try await legacy.summariesAsync()
    try t.expect(migrated.count == 1 && migrated[0].title == "旧会话", "旧会话建立摘要索引")
    try t.expect(legacy.takeWarnings().count == 1 && String(contentsOf: corrupt, encoding: .utf8) == "broken", "损坏会话提示并保留原文件")

    func decode(_ payload: String, transport: ConnectionSettings.Transport = .chatCompletions) throws -> ModelReply {
        var stream = ModelStreamDecoder(transport: transport)
        for byte in payload.utf8 { try stream.append(byte) }
        return try stream.result()
    }
    let textStream = "data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"中文😀\",\"reasoning_content\":\"private\"},\"finish_reason\":null}]}\r\n\r\ndata: {\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
    let textReply = try decode(textStream)
    try t.expect(textReply.text == "中文😀" && textReply.message["reasoning_content"].string == "private", "逐字节中文与推理隔离")
    let calls = [
        #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"set_plan","arguments":"{\"content\":"}},{"index":1,"id":"c2","type":"function","function":{"name":"list_files","arguments":"{}"}}]}}]}"#,
        #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"计划\"}"}}]},"finish_reason":"tool_calls"}]}"#
    ].map { "data: " + $0 + "\n\n" }.joined() + "data: [DONE]\n\n"
    let toolReply = try decode(calls)
    try t.expect(toolReply.calls.count == 2 && JSONValue(json: toolReply.calls[0].arguments)["content"].string == "计划", "多工具分片正确拼接")
    try t.rejects("断流工具不执行") { _ = try decode(calls.replacingOccurrences(of: "data: [DONE]\n\n", with: "")) }
    try t.rejects("截断输出不执行") { _ = try decode(textStream.replacingOccurrences(of: "\"stop\"", with: "\"length\"")) }
    try t.rejects("不完整UTF8不执行") { var d = ModelStreamDecoder(transport: .chatCompletions); try d.append(0xE4); _ = try d.result() }
    let response: JSONValue = ["type": "response.completed", "response": ["status": "completed", "output": [["type": "reasoning", "id": "r1", "encrypted_content": "opaque"], ["type": "function_call", "id": "fc1", "call_id": "c1", "name": "list_files", "arguments": "{}"]]]]
    let responseReply = try decode("data: " + response.json() + "\n\n", transport: .responses)
    try t.expect(responseReply.message["_response_items"].array[0]["id"].string == "r1" && responseReply.calls.count == 1, "Responses完成保留原始items")
    try t.rejects("Responses缺少完成事件") { _ = try decode("data: {\"type\":\"response.output_text.delta\",\"delta\":\"partial\"}\n\n", transport: .responses) }
}
