import SwiftUI
import FrontierUI
import FrontierCore

@main
@MainActor
struct FrontierApp: App {
    private let model: AppModel
    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let testing = args.contains("--ui-testing")
        let retryDemo = testing && args.contains("--ui-retry-demo")
        let backgroundDemo = testing && args.contains("--ui-background-demo")
        let streamDemo = testing && args.contains("--ui-stream-demo")
        let fixture: (any ModelServing)? = streamDemo ? StreamingUIFixture() : backgroundDemo ? BackgroundUIFixture() : retryDemo ? RetryUIFixture() : nil
        model = AppModel(isolated: testing, demo: testing && args.contains("--ui-demo"), modelOverride: fixture)
        if testing && args.contains("--ui-history-demo") {
            for index in 1...23 {
                model.session.title = "History-\(100 + index)"
                model.newSession()
            }
        }
        if testing && args.contains("--ui-navigation-demo") {
            model.session.mode = .chat
            for index in 1...12 {
                model.session.messages.append(TranscriptItem(role: "user", text: "第 \(index) 个问题：如何核对研究结论？"))
                model.session.messages.append(TranscriptItem(role: "assistant", text: "第 \(index) 份答复\n\n这里的**“需要”**表示要回到原文。也支持**\"需要\"**与**普通加粗**。\n\n" + Array(repeating: "每一项结论都需要核对来源、证据和局限，保留资料之间的独立性。", count: 7).joined(separator: "\n\n")))
            }
        }
        if testing && args.contains("--ui-copy-demo") {
            model.session.messages = [
                TranscriptItem(role: "user", text: "请保留这些内容：\n第二行与 emoji 🐶"),
                TranscriptItem(role: "assistant", text: "## 回复示例\n\n**完整内容**与代码：\n```swift\nlet count = 2\n```\n末行 🐶")
            ]
        }
        if testing && args.contains("--ui-richtext-demo") {
            model.session.messages = [TranscriptItem(role: "assistant", text: #"""
            # 数学与表格
            行内 $E=mc^2$ 与 \(\alpha+\beta\)。

            $$
            x=\frac{-b \pm \sqrt{b^2-4ac}}{2a}
            $$

            | 项目 | 数值 | 说明 |
            | :--- | ---: | :---: |
            | 分式 | $\frac{1}{2}$ | 对齐 |
            | `x|y` | 12.5 | A\|B |
            | 缺列 | |

            ```python
            value = '$literal$'
            ```
            """#)]
        }
        if backgroundDemo {
            var group = model.configuration.chat; group.name = "后台验收"; group.connection.model = "fixture-background"
            do {
                try model.saveGroup(group, key: "fixture-key", activate: true)
                model.session.mode = .chat
                model.enableBackgroundFixture()
                Task { @MainActor [model] in
                    while UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(100)) }
                    model.send("执行离线多步任务，验证退到桌面后继续处理。")
                }
            } catch { model.notice = safeError(error) }
        }
        if streamDemo {
            var group = model.configuration.chat; group.name = "流式验收"; group.connection.model = "fixture-stream"
            try? model.saveGroup(group, key: "fixture-key", activate: true)
            model.session.mode = .chat
            model.send("离线流式验收")
        }
        if retryDemo {
            var first = model.configuration.chat; first.name = "测试模型 A"; first.connection.model = "fixture-a"; first.models = ["fixture-a", "fixture-hidden-from-home"]
            var second = ModelGroup(name: "测试模型 B", kind: .chat); second.connection.model = "fixture-b"; second.models = ["fixture-b", "fixture-hidden-from-home"]
            do {
                try model.saveGroup(first, key: "fixture-key-a", activate: true)
                try model.saveGroup(second, key: "fixture-key-b", activate: false)
                model.session.mode = .chat
                model.send("请整理这项计划的三个步骤")
            } catch { model.notice = safeError(error) }
        }
        #else
        model = AppModel()
        #endif
    }
    var body: some Scene {
        WindowGroup {
            FrontierRootView(model: model)
                #if DEBUG
                .task {
                    let args = ProcessInfo.processInfo.arguments
                    if args.contains("--ui-testing") && args.contains("--ui-browser-demo") {
                        let paragraphs = (1...40).map { "<p>网页段落 \($0)：滑动后仍然可以阅读原始资料，核对来源与结论。</p>" }.joined()
                        model.readingBrowser.view.loadHTMLString("""
                        <!doctype html><html lang="zh"><head><meta name="viewport" content="width=device-width,initial-scale=1"><title>网页手势验收</title>
                        <style>body{font:20px -apple-system;padding:20px}p{margin:32px 0}button{font:inherit;padding:16px}</style></head><body>
                        <h1>网页滚动测试</h1><button onclick="this.textContent='网页点击成功'">点击网页按钮</button>
                        \(paragraphs)<p>已到网页底部</p></body></html>
                        """, baseURL: URL(string: "https://browser-fixture.invalid"))
                    }
                }
                #endif
        }
    }
}

#if DEBUG
@MainActor private final class StreamingUIFixture: ModelServing {
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        try await complete(history: history, system: system, tools: tools, onEvent: { _ in })
    }
    func complete(history: [JSONValue], system: String, tools: [JSONValue], onEvent: @escaping @MainActor (ModelEvent) -> Void) async throws -> ModelReply {
        onEvent(.text("已收到第一段流式回答。[核对来源](https://source-fixture.invalid/article)"))
        try await Task.sleep(for: .seconds(180))
        return ModelReply(text: "离线流式验收完成")
    }
}
@MainActor private final class RetryUIFixture: ModelServing {
    private var attempts = 0
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        attempts += 1
        if attempts == 1 { throw FAError("测试模型暂时不可用，请切换模型后重试") }
        return ModelReply(text: "已使用切换后的模型重试原问题。")
    }
}
@MainActor private final class BackgroundUIFixture: ModelServing {
    private var steps = 0
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        try await Task.sleep(for: .seconds(10))
        steps += 1
        if steps == 8 { return ModelReply(text: "后台离线任务已完成。") }
        return ModelReply(calls: [ToolCall(id: "background-\(steps)", name: "set_plan", arguments: "{\"content\":\"已完成离线步骤 \(steps)\"}")])
    }
}
#endif
