import Foundation
import FrontierCore

@MainActor func retryChecks(_ t: Checks, store: SessionStore) async throws {
    var session = ResearchSession(); session.mode = .chat
    let request = "请整理这项计划的三个步骤"
    let failed = try AgentEngine(session: session, store: store, model: ScriptedModel([]), web: FixtureWeb())
    await failed.run(request)
    var saved = try store.load(session.id)
    try t.expect(saved.retryRequest == request && saved.messages.last?.role == "notice", "调用失败保存原请求并可重试")
    saved.draft = "未发送的新草稿"
    let replacement = ScriptedModel([ModelReply(text: "步骤一、二、三。")])
    let retry = try AgentEngine(session: saved, store: store, model: replacement, web: FixtureWeb())
    await retry.run(saved.retryRequest!, resuming: true)
    try t.expect(retry.session.retryRequest == nil && retry.session.messages.last?.text == "步骤一、二、三。", "换模型重试成功清除失败状态")
    try t.expect(retry.session.messages.filter { $0.role == "user" }.count == 1 && replacement.histories[0].filter { $0["role"] == "user" }.count == 1, "重试不重复添加用户消息")
    try t.expect(retry.session.draft == "未发送的新草稿", "重试保留未发送的新草稿")
    let repeated = try AgentEngine(session: saved, store: store, model: ScriptedModel([]), web: FixtureWeb())
    await repeated.run(request, resuming: true)
    try t.expect(repeated.session.retryRequest == request && repeated.session.messages.filter { $0.role == "user" }.count == 1, "重复失败仍可重试且不复制问题")
    var legacy = saved; legacy.pendingRequest = nil; legacy.pendingRequestStarted = nil
    let oldData = try JSONEncoder().encode(legacy)
    let restored = try JSONDecoder().decode(ResearchSession.self, from: oldData)
    try t.expect(restored.retryRequest == request, "旧版错误会话自动从最后用户消息恢复重试")
    var interrupted = saved; interrupted.running = true; try store.save(interrupted)
    try t.expect(store.load(interrupted.id).retryRequest == request && !store.load(interrupted.id).running, "重启后中断请求仍可重试")

    var research = ResearchSession(); research.scope = .documents
    let ws = try store.workspace(research.id)
    let quote = "这是一段足够长的原始资料，支持当前研究结论并用于恢复进度测试。"
    _ = try ws.importText(name: "source.txt", data: Data(quote.utf8))
    let partialModel = try ScriptedModel([
        response("research_plan", ["questions": ["原始资料说明什么？"]]),
        response("read_file", ["path": "inputs/source.txt"]),
        response("record_evidence", ["question_id": "Q1", "source_id": "S1", "finding": "资料支持本次测试结论。", "quote": .string(quote)])
    ])
    let partial = try AgentEngine(session: research, store: store, model: partialModel, web: FixtureWeb())
    await partial.run("研究这份资料")
    let checkpoint = try store.load(research.id)
    let notebook = checkpoint.notebook!
    let finalModel = try ScriptedModel([
        response("review_research", ["status": "ready", "assessment": "已核对现有连续原文证据。", "limitations": "仅使用导入资料。"]),
        response("finalize_answer", ["content": "# 恢复后的研究\n\n原始资料支持此结论。[S1]"])
    ])
    let resumed = try AgentEngine(session: checkpoint, store: store, model: finalModel, web: FixtureWeb())
    await resumed.run(checkpoint.retryRequest!, resuming: true)
    try t.expect(resumed.session.notebook?.done == true && resumed.session.retryRequest == nil, "研究中断后重试完成原报告")
    try t.expect(resumed.session.notebook?.id == notebook.id && resumed.session.notebook?.revision == notebook.revision && resumed.session.notebook?.followups == notebook.followups && resumed.session.notebook?.notes.count == 1, "重试保留研究版本、问题和已收集证据")
    try t.expect(resumed.session.messages.filter { $0.role == "user" }.count == 1 && resumed.session.messages.filter { $0.role == "tool" }.count == 5, "研究重试不重跑已完成的资料步骤")
}
