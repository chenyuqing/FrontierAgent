import Foundation
import FrontierCore
import FrontierUI

@MainActor func checkSessionDeletion() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FA-delete-checks-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let app = AppModel(root: root, isolated: true)
    var checks = 0
    func expect(_ value: Bool, _ title: String) throws { guard value else { throw FAError(title) }; checks += 1 }
    var group = app.configuration.chat; group.connection.model = "fixture-model"
    try app.saveGroup(group, key: "fixture-delete-key", activate: true)
    let first = app.session.id
    app.session.messages = [TranscriptItem(role: "user", text: "待删除的问题")]; app.persist()
    app.newSession(); let second = app.session.id; app.session.draft = "保留草稿"; app.persist()
    app.session.running = true
    do { try app.deleteSession(first); throw FAError("运行中不应删除") } catch { try expect(app.sessions.contains { $0.id == first }, "运行中保留记录") }
    app.session.running = false
    try app.deleteSession(first)
    try expect(app.session.id == second && app.session.draft == "保留草稿", "删除其他会话保留当前草稿")
    try app.deleteSession(second)
    try expect(app.session.id != second && app.session.messages.isEmpty && app.session.draft.isEmpty, "删除当前会话回到空白对话")
    app.persist()
    try expect(!app.sessions.contains { $0.id == first || $0.id == second }, "后续保存不复活已删除记录")
    try expect(app.key == "fixture-delete-key" && app.settings.model == "fixture-model", "删除对话保留模型和密钥")
    let restored = AppModel(root: root, isolated: true)
    try expect(!restored.sessions.contains { $0.id == first || $0.id == second }, "重启不恢复删除的对话")
    print("PASS: \(checks) session-deletion state checks.")
}
