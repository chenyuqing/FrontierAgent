import Foundation
import FrontierCore
import FrontierUI

@MainActor private final class DraftFixture: ModelServing {
    var waiting: CheckedContinuation<ModelReply, Never>?
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        await withCheckedContinuation { waiting = $0 }
    }
}

@MainActor func checkDraftDuringRequest() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FA-draft-check-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = DraftFixture()
    let app = AppModel(root: root, isolated: true, modelOverride: fixture)
    var group = app.configuration.chat
    group.connection.endpoint = "https://fixture.invalid/v1"; group.connection.model = "fixture"
    try app.saveGroup(group, key: "fixture-key", activate: true)
    app.session.mode = .chat
    app.session.draft = "original question"
    app.send()
    app.session.draft = "draft typed before startup"
    for _ in 0..<200 where fixture.waiting == nil { try await Task.sleep(for: .milliseconds(5)) }
    guard let waiting = fixture.waiting else { app.stop(); throw FAError("模型 fixture 没有启动") }
    let startupPreserved = app.session.draft == "draft typed before startup"
    app.session.draft = "next unsent question 中文😀"
    waiting.resume(returning: ModelReply(text: "answer")); fixture.waiting = nil
    for _ in 0..<200 where app.session.running { try await Task.sleep(for: .milliseconds(5)) }
    guard startupPreserved, !app.session.running, app.session.draft == "next unsent question 中文😀" else {
        throw FAError("运行状态更新覆盖了未发送草稿")
    }
    let stored = try SessionStore(root: root).load(app.session.id)
    guard stored.draft == app.session.draft,
          app.session.messages.filter({ $0.role == "user" }).map(\.text) == ["original question"] else {
        throw FAError("草稿或原问题持久化错误")
    }
    print("PASS: 4 in-flight draft preservation checks.")
}

@MainActor func checkImportAndHistory() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let app = AppModel(root: root, isolated: true)
    let good = root.appendingPathComponent("good.txt"), missing = root.appendingPathComponent("missing.txt")
    func waitForImport() async throws {
        for _ in 0..<500 where app.importingFiles { try await Task.sleep(for: .milliseconds(10)) }
        guard !app.importingFiles else { throw FAError("导入超时") }
    }
    try Data("first".utf8).write(to: good)
    app.importFiles([missing, good]); try await waitForImport()
    guard app.files.count == 1, app.importResults.filter({ $0.error != nil }).count == 1 else { throw FAError("部分失败未保留成功项") }
    try Data("retry".utf8).write(to: missing)
    app.retryFailedImports(); try await waitForImport()
    guard app.files.count == 2, app.importResults.count == 2, app.importResults.allSatisfy({ $0.path != nil }) else { throw FAError("重试未正确合并成功项") }
    let saved = app.session.id
    app.newSession()
    guard app.importResults.isEmpty else { throw FAError("新会话显示了旧的导入结果") }
    try app.renameSession(saved, title: " 已改名 ")
    guard app.sessions.contains(where: { $0.id == saved && $0.title == "已改名" && $0.state == "草稿" }) else { throw FAError("重命名未更新历史摘要") }
    app.select(saved)
    guard app.session.title == "已改名", app.files.count == 2 else { throw FAError("恢复的标题或文件不完整") }
    app.importFiles([good, missing]); app.cancelImport(); try await waitForImport()
    guard app.files.count == 2, app.importResults.filter({ $0.error != nil }).count == 2 else { throw FAError("取消导入仍产生了新文件") }
    print("PASS: 6 batch import, cancellation, retry and history checks.")
}
