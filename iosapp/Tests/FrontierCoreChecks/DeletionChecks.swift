import Foundation
import FrontierCore

@MainActor func deletionChecks(_ t: Checks, root: URL) throws {
    let store = try SessionStore(root: root.appendingPathComponent("deletion"))
    let first = ResearchSession(), other = ResearchSession()
    try store.save(first); try store.save(other)
    let workspace = try store.workspace(first.id), keep = try store.workspace(other.id)
    _ = try workspace.write("outputs/report.md", content: "Delete this report")
    _ = try keep.write("outputs/keep.md", content: "Keep this report")
    try FileManager.default.createSymbolicLink(at: workspace.root.appendingPathComponent("outputs/linked"), withDestinationURL: keep.root)
    try store.delete(first.id)
    try t.expect(!(try store.sessions()).contains { $0.id == first.id }, "删除后历史记录消失")
    try t.expect(!FileManager.default.fileExists(atPath: workspace.root.path), "删除会话同时清理工作区")
    try t.expect(try keep.read("outputs/keep.md") == "Keep this report" && store.load(other.id).id == other.id, "嵌套符号链接不会删除其他会话")
    try store.delete(first.id)
    try t.expect(try store.sessions().count == 1, "重复删除不影响其他记录")
    let linked = ResearchSession(); try store.save(linked)
    let link = store.root.appendingPathComponent("workspaces/" + linked.id.uuidString)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: keep.root)
    try t.rejects("拒绝被替换的会话根路径") { try store.delete(linked.id) }
    try t.expect(try store.load(linked.id).id == linked.id && keep.read("outputs/keep.md") == "Keep this report", "无效路径校验在任何删除之前完成")
}
