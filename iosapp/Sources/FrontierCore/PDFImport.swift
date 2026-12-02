import Foundation
import PDFKit

public enum PDFImport {
    public static let maxBytes = 20 * 1_048_576
    /// Runs off the UI thread; only the extracted text enters the research workspace.
    public static func text(_ data: Data, name: String, progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> Data {
        guard data.count <= maxBytes else { throw FAError("PDF 最多 20 MB，请拆分后导入") }
        guard let document = PDFDocument(data: data) else { throw FAError("无法打开此 PDF，文件可能损坏") }
        guard !document.isLocked, document.allowsCopying else { throw FAError("PDF 有密码或不允许提取文字，请导入可读取的副本") }
        guard document.pageCount > 0, document.pageCount <= 200 else { throw FAError("PDF 需为 1–200 页，请拆分后导入") }
        var output = Data("来源 PDF：\(name)\n共 \(document.pageCount) 页。以下为文字层提取，图表与扫描内容未识别，请结合原件核对。\n".utf8)
        var readable = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            progress(index + 1, document.pageCount)
            let text = document.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty { readable += 1 }
            let segment = "\n\n--- 第 \(index + 1) 页 ---\n" + (text.isEmpty ? "[本页无可提取文字，可能是扫描页，需要 OCR；不可作为已读取的正文证据。]" : text)
            output.append(contentsOf: segment.utf8)
            guard output.count <= Workspace.maxBytes else { throw FAError("PDF 提取文字超过 1 MB，请拆分后导入") }
        }
        guard readable > 0 else { throw FAError("这份 PDF 没有文字层，可能是扫描件。请先进行 OCR，再导入研究") }
        return output
    }
}
