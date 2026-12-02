import Foundation
import FrontierCore
import FrontierUI

@MainActor final class RetrySettingsFixture: ModelServing {
    var histories: [[JSONValue]] = []
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        histories.append(history)
        if histories.count == 1 { throw FAError("模型连接失败") }
        return ModelReply(text: "已重试成功")
    }
}

@MainActor func main() async throws {
    try await checkDraftDuringRequest()
    try checkConversationReadingPosition()
    try checkSessionDeletion()
    try await checkImportAndHistory()
    var count = 0
    func expect(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
        guard try condition() else { throw FAError("验证失败：" + label) }; count += 1
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FA-group-checks-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var old = ConnectionSettings(); old.endpoint = "https://old.invalid/v1"; old.model = "legacy-model"; old.transport = .codexCLI
    try JSONEncoder().encode(old).write(to: root.appendingPathComponent("connection.json"))
    let app = AppModel(root: root, isolated: true)
    try expect(ConnectionSettings().model.isEmpty, "新配置没有预设模型名称")
    let seedRoot = root.appendingPathComponent("old-placeholder")
    try FileManager.default.createDirectory(at: seedRoot, withIntermediateDirectories: true)
    var seed = ConnectionSettings(); seed.model = "deepseek-chat"
    try JSONEncoder().encode(seed).write(to: seedRoot.appendingPathComponent("connection.json"))
    let migratedSeed = AppModel(root: seedRoot, isolated: true)
    try expect(migratedSeed.settings.model.isEmpty, "旧版未填写密钥的默认占位模型被清除")
    try expect(app.settings == old && app.chatGroups.count == 1, "旧连接自动迁移")
    try expect(app.imageAvailability == .notConfigured, "没有生图组时准确识别未配置")
    let initialID = app.configuration.chatID
    var first = app.configuration.chat; first.name = "服务商 A"; first.models = ["legacy-model", "model-2"]; first.connection.effort = "xhigh"
    try app.saveGroup(first, key: "key-a-fixture", activate: true)
    var second = ModelGroup(name: "服务商 B", kind: .chat)
    second.connection.endpoint = "https://second.invalid/api/v2"; second.connection.model = "chat-b"; second.models = ["chat-b", "chat-c"]
    try app.saveGroup(second, key: "key-b-fixture", activate: true)
    try expect(app.settings.model == "chat-b" && app.key == "key-b-fixture", "新模型组使用独立密钥")
    app.selectGroup(initialID, kind: .chat)
    try expect(app.key == "key-a-fixture" && app.settings.transport == .codexCLI, "切回原组恢复协议与密钥")
    app.selectModel("model-2", group: first)
    try expect(app.settings.model == "model-2" && app.key == "key-a-fixture", "组内切换已获取模型")
    var picture = ModelGroup(name: "画图 A", kind: .image); picture.connection.endpoint = "https://pictures.invalid/v1"; picture.connection.model = "draw-a"
    try app.saveGroup(picture, key: "image-key-a", activate: true)
    try expect(app.imageAvailability == .ready, "启用且有独立密钥时可生图")
    var picture2 = ModelGroup(name: "画图 B", kind: .image); picture2.connection.endpoint = "https://pictures2.invalid/v1"; picture2.connection.model = "draw-b"
    try app.saveGroup(picture2, key: "image-key-b", activate: false)
    try expect(app.imageGroup?.id == picture.id && app.configuration.chatID == initialID, "生图选择不改变对话模型")
    app.selectGroup(picture2.id, kind: .image)
    try expect(app.imageGroup?.connection.model == "draw-b" && app.key(for: picture2) == "image-key-b" && app.key == "key-a-fixture", "生图多组切换与对话凭据隔离")
    app.selectGroup(nil, kind: .image)
    try expect(app.imageGroup == nil && app.imageGroups.count == 2, "关闭生图保留配置")
    try expect(app.imageAvailability == .disabled, "关闭生图不误报未配置")
    app.selectGroup(picture.id, kind: .image)
    app.session.running = true
    app.selectGroup(second.id, kind: .chat)
    try expect(app.configuration.chatID == initialID, "运行中不会换组")
    app.session.running = false
    let persisted = try Data(contentsOf: root.appendingPathComponent("model-groups.json"))
    let text = String(decoding: persisted, as: UTF8.self)
    try expect(!text.contains("key-a-fixture") && !text.contains("image-key-a"), "模型组 JSON 不含任何密钥")
    let restored = AppModel(root: root, isolated: true)
    try expect(restored.configuration.chatID == initialID && restored.settings.model == "model-2" && restored.imageGroup?.id == picture.id && restored.configuration.groups.count == 4, "重启恢复所有组与选择")
    try expect(restored.settings.effort == "xhigh", "极高推理强度独立保存并恢复")
    try expect(restored.imageAvailability == .missingKey, "组存在但密钥不可用时准确提示补充密钥")
    try app.removeGroup(picture.id)
    try expect(app.imageGroup == nil && app.imageGroups.count == 1, "删除选中生图组后关闭生图")
    try app.removeGroup(initialID)
    try expect(app.settings.model == "chat-b" && app.key == "key-b-fixture", "删除当前对话组后使用剩余组")
    do { try app.removeGroup(second.id); throw CancellationError() } catch is FAError { count += 1 }
    try expect(app.chatGroups.count == 1, "保留至少一个对话组")
    // A corrupt saved configuration must not partially replace the safe in-memory fallback.
    try Data("{\"groups\":[],\"chatID\":\"\(initialID)\"}".utf8).write(to: root.appendingPathComponent("model-groups.json"))
    let broken = AppModel(root: root, isolated: true)
    try expect(broken.notice != nil && !broken.chatGroups.isEmpty, "坏配置可报错且不崩溃")
    let retryFixture = RetrySettingsFixture()
    let retryApp = AppModel(root: root.appendingPathComponent("retry"), isolated: true, modelOverride: retryFixture)
    var modelA = retryApp.configuration.chat; modelA.connection.model = "model-a"
    try retryApp.saveGroup(modelA, key: "fixture-key-a", activate: true)
    var modelB = ModelGroup(name: "模型 B", kind: .chat); modelB.connection.model = "model-b"
    try retryApp.saveGroup(modelB, key: "fixture-key-b", activate: false)
    retryApp.session.mode = .chat; retryApp.session.draft = "保留原问题"
    retryApp.send()
    for _ in 0..<100 { if !retryApp.session.running { break }; try await Task.sleep(for: .milliseconds(10)) }
    try expect(retryApp.canRetry && retryApp.session.retryRequest == "保留原问题" && retryApp.session.draft.isEmpty, "真实发送失败后无需输入即可重试")
    retryApp.selectGroup(modelB.id, kind: .chat)
    try expect(retryApp.canRetry && retryApp.settings.model == "model-b", "切换模型后保留重试入口")
    retryApp.session.draft = "另一个未发送问题"
    retryApp.retryLastRequest()
    try expect(!retryApp.canRetry, "运行中禁用重复重试")
    for _ in 0..<100 { if !retryApp.session.running { break }; try await Task.sleep(for: .milliseconds(10)) }
    try expect(!retryApp.canRetry && retryApp.session.messages.last?.text == "已重试成功" && retryFixture.histories.count == 2, "重试完成并清除入口")
    try expect(retryApp.session.messages.filter { $0.role == "user" }.count == 1 && retryApp.session.draft == "另一个未发送问题" && retryApp.session.modelIdentity?.contains(modelB.id.uuidString) == true, "重试使用切换后的模型且保留草稿与原消息")
    print("PASS: \(count) model-group migration, selection, isolation and persistence checks; temporary storage only.")
}
try await main()
