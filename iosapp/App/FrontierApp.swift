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
        model = AppModel(isolated: testing, demo: testing && args.contains("--ui-demo"), modelOverride: retryDemo ? RetryUIFixture() : nil)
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
    var body: some Scene { WindowGroup { FrontierRootView(model: model) } }
}

#if DEBUG
@MainActor private final class RetryUIFixture: ModelServing {
    private var attempts = 0
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        attempts += 1
        if attempts == 1 { throw FAError("测试模型暂时不可用，请切换模型后重试") }
        return ModelReply(text: "已使用切换后的模型重试原问题。")
    }
}
#endif
