import SwiftUI
import PDFKit

struct PDFExportButton: View {
    @Bindable var model: AppModel
    let path: String
    @ViewState<URL?> private var exported: URL?
    @ViewState<Bool> private var busy = false
    @ViewState<String> private var progress = "正在排版…"
    @ViewState<Task<Void, Never>?> private var exportTask = nil
    var body: some View {
        #if os(iOS)
        if let exported {
            ShareLink(item: exported) { Label("分享 PDF", systemImage: "square.and.arrow.up") }.font(.subheadline)
        } else {
            Button {
                busy = true
                exportTask = Task { @MainActor in
                    do { exported = try await model.exportPDFAsync(path) { progress = $0 } }
                    catch is CancellationError {} catch { model.notice = error.localizedDescription }
                    busy = false; exportTask = nil
                }
            } label: { Label(busy ? progress : "生成 PDF", systemImage: "doc.richtext") }.font(.subheadline).disabled(busy)
            if busy { Button("取消", role: .cancel) { exportTask?.cancel() }.font(.caption) }
        }
        #else
        EmptyView()
        #endif
    }
}
#if os(iOS)
struct PDFPreview: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; view.document = PDFDocument(url: url); return view }
    func updateUIView(_ view: PDFView, context: Context) {}
}
#else
struct PDFPreview: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; view.document = PDFDocument(url: url); return view }
    func updateNSView(_ view: PDFView, context: Context) {}
}
#endif
