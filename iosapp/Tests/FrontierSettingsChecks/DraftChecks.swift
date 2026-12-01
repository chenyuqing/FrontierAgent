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
