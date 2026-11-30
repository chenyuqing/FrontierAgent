import SwiftUI
import PDFKit

struct PDFExportButton: View {
    @Bindable var model: AppModel
    let path: String
    @ViewState<URL?> private var exported: URL?
    @ViewState<Bool> private var busy = false
    var body: some View {
        #if os(iOS)
        if let exported {
            ShareLink(item: exported) { Label("分享 PDF", systemImage: "square.and.arrow.up") }.font(.subheadline)
        } else {
            Button {
                busy = true
                Task { @MainActor in
                    await Task.yield()
                    do { exported = try model.exportPDF(path) } catch { model.notice = error.localizedDescription }
                    busy = false
                }
            } label: { Label(busy ? "正在排版…" : "生成 PDF", systemImage: "doc.richtext") }.font(.subheadline).disabled(busy)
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
