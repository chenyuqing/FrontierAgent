import Foundation
import FrontierCore

@MainActor func webChatChecks(_ t: Checks, store: SessionStore) async throws {
    let chatTools = ToolCatalog.tools(mode: .chat, scope: .documents)
    try t.expect(chatTools.contains { $0["function"]["name"] == "web_search" } && chatTools.contains { $0["function"]["name"] == "web_open" }, "普通对话提供搜索和正文读取，与研究范围无关")
    try t.expect(!chatTools.contains { $0["function"]["name"] == "research_plan" }, "普通对话不强制研究流程")
    try t.expect(!ToolCatalog.tools(mode: .research, scope: .documents).contains { $0["function"]["name"] == "web_search" }, "资料研究保持只读导入资料")
    var chat = ResearchSession(); chat.mode = .chat
    let web = FixtureWeb()
    let script = try ScriptedModel([
        ModelReply(text: "没有可用的联网检索工具"),
        response("web_search", ["query": "核实最新信息"]),
        response("web_open", ["url": "https://one.example/article"]),
        ModelReply(text: "已核对来源 https://one.example/article")
    ])
    let engine = try AgentEngine(session: chat, store: store, model: script, web: web)
    await engine.run("帮我联网核实最新信息")
    try t.expect(web.searchCount == 1 && web.openCount == 1, "普通对话实际执行搜索与读取")
    try t.expect(engine.session.retryRequest == nil && engine.session.notebook == nil, "普通联网回答完成且不创建研究笔记")
    try t.expect(engine.session.messages.filter { $0.role == "tool" && $0.success == true }.count == 2, "对话展示真实联网步骤")
    try t.expect(!engine.session.messages.contains { $0.text == "没有可用的联网检索工具" }, "纠正过时的无联网工具判断")
    try t.expect(script.systems[0].contains("普通对话按需联网"), "普通对话提示按需检索")
    let plainWeb = FixtureWeb()
    let plain = try AgentEngine(session: chat, store: store, model: ScriptedModel([ModelReply(text: "你好")]), web: plainWeb)
    await plain.run("你好")
    try t.expect(plainWeb.searchCount == 0 && plainWeb.openCount == 0 && plain.session.retryRequest == nil, "日常聊天不强制联网")
    let stubborn = ScriptedModel([ModelReply(text: "没有可用的联网检索工具"), ModelReply(text: "我无法联网")])
    let stopped = try AgentEngine(session: chat, store: store, model: stubborn, web: FixtureWeb())
    await stopped.run("请查资料")
    try t.expect(stubborn.histories.count == 2 && stopped.session.retryRequest != nil && stopped.session.status.contains("未调用"), "能力纠正最多一次，失败可重试")
    let quoted = try AgentEngine(session: chat, store: store, model: ScriptedModel([ModelReply(text: "“我无法联网”是一句能力说明。")]), web: FixtureWeb())
    await quoted.run("解释这句话")
    try t.expect(quoted.session.retryRequest == nil, "引用能力说明不会误触发纠正")
    var online = chat; online.mode = .web
    let onlineModel = ScriptedModel([ModelReply(text: "你好")])
    await (try AgentEngine(session: online, store: store, model: onlineModel, web: FixtureWeb())).run("你好")
    try t.expect(onlineModel.systems[0].contains("联网问答/研究优先"), "联网问答优先检索")
    let cliPrompt = try JSONValue(json: String(decoding: CodexCodec.prompt(history: [], system: "fixture", tools: chatTools), as: UTF8.self))
    try t.expect(cliPrompt["tools"].array.contains { $0["function"]["name"] == "web_search" }, "CLI 普通对话同样收到联网工具")
}
