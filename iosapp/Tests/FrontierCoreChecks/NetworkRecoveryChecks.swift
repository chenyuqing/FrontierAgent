import Foundation
import FrontierCore

@MainActor private final class InterruptedModel: ModelServing {
    var replies: [Result<ModelReply, Error>]
    var histories: [[JSONValue]] = []
    init(_ replies: [Result<ModelReply, Error>]) { self.replies = replies }
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        histories.append(history)
        guard !replies.isEmpty else { throw FAError("Fixture exhausted") }
        return try replies.removeFirst().get()
    }
}

@MainActor func networkRecoveryChecks(_ t: Checks, store: SessionStore) async throws {
    var session = ResearchSession(); session.mode = .chat
    let tool = try response("web_open", ["url": "https://one.example/article"])
    let model = InterruptedModel([.success(tool), .failure(ModelNetworkError(.networkConnectionLost)), .success(ModelReply(text: "已核对来源，继续回答。"))])
    let web = FixtureWeb()
    var states: [String] = []
    let engine = try AgentEngine(session: session, store: store, model: model, web: web) { states.append($0.status) }
    await engine.run("查资料")
    try t.expect(engine.session.retryRequest == nil && engine.session.messages.last?.text == "已核对来源，继续回答。", "CLI 断线自动恢复本轮")
    try t.expect(web.openCount == 1 && model.histories.count == 3 && model.histories[1] == model.histories[2], "重连复用上下文、不重跑成功工具")
    try t.expect(states.contains { $0.contains("正在重连 1/2") }, "重连进度显示在界面")
    try t.expect(engine.session.messages.filter { $0.role == "user" }.count == 1, "自动重连不重复问题")

    let unavailable = InterruptedModel(Array(repeating: .failure(URLError(.networkConnectionLost)), count: 3))
    let exhausted = try AgentEngine(session: session, store: store, model: unavailable, web: FixtureWeb())
    await exhausted.run("保留这次请求")
    try t.expect(unavailable.histories.count == 3 && exhausted.session.retryRequest == "保留这次请求", "直接接口连续断线最多重连两次、仍可手动重试")

    let denied = InterruptedModel([.failure(FAError("认证失败"))])
    let noRetry = try AgentEngine(session: session, store: store, model: denied, web: FixtureWeb())
    await noRetry.run("不要重试认证错误")
    try t.expect(denied.histories.count == 1 && noRetry.session.status == "认证失败", "认证错误不自动重试")

    let cancelled = InterruptedModel([.failure(URLError(.timedOut))])
    var reconnecting = false
    let stopped = try AgentEngine(session: session, store: store, model: cancelled, web: FixtureWeb()) { if $0.status.contains("正在重连") { reconnecting = true } }
    let task = Task { await stopped.run("停止重连") }
    for _ in 0..<100 { if reconnecting { break }; try await Task.sleep(for: .milliseconds(10)) }
    task.cancel(); await task.value
    try t.expect(reconnecting && cancelled.histories.count == 1 && stopped.session.status == "已停止，进度已保留", "重连等待期间停止立即生效")
    try t.expect(!NetworkRecovery.isTransient(URLError(.serverCertificateUntrusted)) && !NetworkRecovery.isTransient(URLError(.cancelled)), "证书错误和取消不得重试")

    let blocked = InterruptedModel([.success(try response("web_open", ["url": "https://source.example/article?secret=private#part"])), .success(ModelReply(text: "改用其他来源"))])
    let source = try AgentEngine(session: session, store: store, model: blocked, web: FailedSource())
    await source.run("读取来源")
    let detail = source.session.messages.first { $0.role == "tool" }?.detail ?? ""
    try t.expect(detail.contains("https://source.example/article") && !detail.contains("private") && !detail.contains("#part"), "失败步骤显示来源，隐藏链接查询参数")
}

@MainActor private final class FailedSource: WebReading {
    func search(_ query: String) async throws -> JSONValue { throw FAError("无法搜索") }
    func open(_ url: String, offset: Int) async throws -> JSONValue { throw FAError("网页主页面跳转到不支持的地址") }
    func cancel() {}
}
