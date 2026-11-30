import SwiftUI
import UniformTypeIdentifiers
import FrontierCore
import PDFKit

extension View {
    @ViewBuilder func apiKeyInput() -> some View {
        #if os(iOS)
        // Keys use our Keychain storage, not website password autofill/save prompts.
        self.fieldInput().textContentType(.oneTimeCode).keyboardType(.asciiCapable)
        #else
        self.fieldInput()
        #endif
    }
    @ViewBuilder func fieldInput() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        self.autocorrectionDisabled()
        #endif
    }
}
struct FilesView: View {
    @Bindable var model: AppModel
    @ViewState<Bool> private var importing = false
    @ViewState<WorkspaceFile?> private var selected: WorkspaceFile?
    var body: some View {
        List {
            Section {
                Button { importing = true } label: { Label("导入资料", systemImage: "plus.circle.fill") }.disabled(model.session.running || model.importingFiles).accessibilityIdentifier("importFiles")
                if model.importingFiles { ProgressView("正在提取资料文字…") }
            } footer: { Text("文本、Markdown、CSV、JSON 最多 1 MB；PDF 最多 20 MB、200 页，提取文字最多 1 MB。保留原始页码；扫描件需要先做 OCR。") }
            fileSection("导入的资料", prefix: "inputs/", symbol: "doc.text")
            fileSection("报告与生成文件", prefix: "outputs/", symbol: "doc.richtext")
        }.overlay(alignment: .center) {
            if model.files.isEmpty { ContentUnavailableView("给研究添加一些线索", systemImage: "folder.badge.plus", description: Text("导入资料后，可以结合网页研究，\n也可以选择“仅导入资料”。")).allowsHitTesting(false).padding(.top, 80) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .plainText, .text, .json, .commaSeparatedText, UTType(filenameExtension: "md") ?? .plainText], allowsMultipleSelection: true) { result in
            switch result { case .success(let urls): model.importFiles(urls); case .failure(let error): model.notice = safeError(error) }
        }
        .sheet(item: $selected) { file in
            NavigationStack {
                ScrollView { Group {
                    if file.path.hasSuffix(".pdf"), let url = model.fileURL(file.path) { PDFPreview(url: url).frame(minHeight: 600) }
                    else if file.isImage, let url = model.fileURL(file.path) { GeneratedImageView(url: url) }
                    else if file.path.hasSuffix(".md") { MarkdownView(text: model.readFile(file.path)) }
                    else { Text(model.readFile(file.path)).font(.system(.callout, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                }.padding(20).frame(maxWidth: 800).frame(maxWidth: .infinity) }
                    .navigationTitle(file.name).toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { selected = nil } }
                        ToolbarItem { if file.path.hasSuffix(".md") { PDFExportButton(model: model, path: file.path) } }
                        ToolbarItem { if let url = model.fileURL(file.path) { ShareLink(item: url) { Label("导出文件", systemImage: "square.and.arrow.up") } } }
                    }
            }.frame(minWidth: 280, minHeight: 420)
        }
    }
    @ViewBuilder private func fileSection(_ title: String, prefix: String, symbol: String) -> some View {
        let entries = model.files.filter { $0.path.hasPrefix(prefix) }
        if !entries.isEmpty {
            Section(title) {
                ForEach(entries) { file in
                    Button { selected = file } label: {
                        HStack(spacing: 14) {
                            Image(systemName: file.isImage ? "photo" : symbol).foregroundStyle(FAStyle.accent)
                            VStack(alignment: .leading, spacing: 4) { Text(file.name).foregroundStyle(.primary).lineLimit(2); Text(file.path).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                            Spacer(minLength: 4); Text(ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file)).font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 5)
                    }
                }
            }
        }
    }
}
struct BrowserView: View {
    @Bindable var model: AppModel
    @ViewState<String> private var address = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "lock").foregroundStyle(.secondary)
                TextField("输入 HTTPS 来源网址", text: $address).fieldInput().onSubmit(open)
                if model.browser.busy { ProgressView().controlSize(.small) }
                Button(action: open) { Image(systemName: "arrow.right.circle.fill").font(.title2).frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("打开网页").disabled(model.session.running || address.trimmed.isEmpty)
            }.padding(.horizontal, 16).background(.bar)
            if model.session.running { Text("研究正在读取网页。停止任务后可手动浏览。").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(10).background(FAStyle.fill) }
            ZStack {
                BrowserSurface(reader: model.browser).allowsHitTesting(!model.session.running)
                if model.browser.address.isEmpty && !model.browser.busy { ContentUnavailableView("从来源理解答案", systemImage: "globe", description: Text("研究时，这里会展示正在读取的网页。\n你也可以直接打开 HTTPS 资料网址。")).frame(maxWidth: .infinity, maxHeight: .infinity).background(FAStyle.background) }
            }
        }.onChange(of: model.browser.address) { _, value in address = value }
            .onAppear { address = model.browser.address }
    }
    private func open() {
        guard !model.session.running else { return }
        Task { do { try await model.browser.show(address) } catch { model.notice = safeError(error) } }
    }
}
struct EvidenceView: View {
    let notebook: ResearchNotebook?
    let open: (String) -> Void
    @ViewState<ResearchSource?> private var selected: ResearchSource?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                if let notebook {
                    Section { Text("每条证据都保存了实际读到的原文。来源数量不代表来源彼此独立，请结合研究复核阅读。").font(.callout).foregroundStyle(.secondary) }
                    ForEach(notebook.questions) { question in
                        Section(question.id + " · " + question.question) {
                            ForEach(notebook.notes.filter { $0.questionID == question.id }) { note in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(note.finding)
                                    Text("“\(note.quote)”").font(.subheadline).foregroundStyle(.secondary)
                                    if let source = notebook.sources.first(where: { $0.id == note.sourceID }) { Button("[\(source.id)] \(source.title)") { selected = source }.font(.caption) }
                                }.padding(.vertical, 6)
                            }
                        }
                    }
                    Section("全部已读来源") { ForEach(notebook.sources) { source in Button { selected = source } label: { VStack(alignment: .leading, spacing: 5) { Text("[\(source.id)] \(source.title)"); Text(source.url).font(.caption).foregroundStyle(.secondary).lineLimit(2) } } } }
                }
            }.navigationTitle("证据与来源").toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.frame(minWidth: 280, minHeight: 420)
            .sheet(item: $selected) { source in SourceView(source: source, open: { selected = nil; open(source.url) }) }
    }
}
struct SourceView: View {
    let source: ResearchSource
    let open: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(source.title).font(.title2.bold())
                    Text(source.url).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Label("读取于 \(source.accessedAt.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                    if source.kind == "web" { Button("打开原网页", systemImage: "safari", action: open).buttonStyle(.bordered) }
                    Divider()
                    Text(source.text).textSelection(.enabled).lineSpacing(5)
                    Text("正文位置 \(source.offset)–\(source.offset + source.text.count)，全文共 \(source.total) 字符").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: 780, alignment: .leading).padding(20).frame(maxWidth: .infinity)
            }.navigationTitle("来源 \(source.id)").toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.frame(minWidth: 280, minHeight: 420)
    }
}
