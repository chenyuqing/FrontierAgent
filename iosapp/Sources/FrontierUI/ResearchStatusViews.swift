import SwiftUI
import FrontierCore

struct SourceDestination: Identifiable {
    let url: String
    var id: String { url }
}

struct SourceBrowserPanel: View {
    let url: String
    let close: () -> Void
    @ViewState<WebReader> private var reader = WebReader()
    @ViewState<String> private var error = ""
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("当前网页 · 采集时的原文保留在证据中").font(.caption).foregroundStyle(.secondary).padding(10)
                if reader.busy { ProgressView().padding(8) }
                if !error.isEmpty { Text(error).font(.callout).padding() }
                BrowserSurface(reader: reader)
            }.navigationTitle("阅读来源")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成", action: close).accessibilityIdentifier("closeSourceReader") }
                    ToolbarItem { Button("重新加载", systemImage: "arrow.clockwise") { load() } }
                }
        }.task(id: url) {
            error = ""
            do {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--ui-testing"), URL(string: url)?.host == "source-fixture.invalid" {
                    try await reader.loadHTMLFixture("<html><body><h1>独立来源阅读验收</h1><p>研究仍在继续。</p></body></html>")
                } else { try await reader.show(url) }
                #else
                try await reader.show(url)
                #endif
            } catch is CancellationError {} catch { self.error = safeError(error) }
        }.onDisappear { reader.cancel() }
            .accessibilityIdentifier("independentSourceReader")
    }
    private func load() { Task { do { try await reader.show(url); error = "" } catch { self.error = safeError(error) } } }
}

struct TaskSummaryView: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top) {
                Text(model.session.running ? (model.session.notebook?.phaseTitle ?? "正在回答") : "任务已暂停").font(.caption.weight(.semibold))
                Spacer()
                if model.session.running, let start = model.requestStartedAt { Text(start, style: .timer).font(.caption.monospacedDigit()) }
            }
            if let notebook = model.session.notebook {
                let covered = Set(notebook.notes.map(\.questionID)).count
                Text("已覆盖 \(covered)/\(notebook.questions.count) 个问题 · \(notebook.sources.count) 份来源").font(.caption).foregroundStyle(.secondary)
                let missing = notebook.questions.filter { question in !notebook.notes.contains { $0.questionID == question.id } }
                if !missing.isEmpty { Text("待补充：" + missing.map(\.id).joined(separator: "、")).font(.caption2).foregroundStyle(.secondary) }
            }
            if !model.session.running { Text(model.session.status).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
            if let saved = model.session.checkpointAt {
                HStack(spacing: 3) { Image(systemName: "checkmark.icloud"); Text("进度保存于"); Text(saved, style: .time) }.font(.caption2).foregroundStyle(.secondary)
            }
            if model.session.uncertainImageRequest == true { Text("上次生图结果待确认，未自动重复请求。").font(.caption).foregroundStyle(.orange) }
        }.accessibilityElement(children: .combine).accessibilityIdentifier("taskSummary")
    }
}
