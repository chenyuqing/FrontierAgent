import XCTest
import UIKit
import PDFKit
import FrontierCore
import FrontierUI

final class ResearchImprovementsTests: XCTestCase {
    @MainActor func testPDFImportAndReportPagination() throws {
        let fixture = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { context in
            for page in 1...2 { context.beginPage(); "第 \(page) 页的原始材料，包含可追溯的研究依据。".draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 16)]) }
        }
        let text = String(decoding: try PDFImport.text(fixture, name: "材料.pdf"), as: UTF8.self)
        XCTAssertTrue(text.contains("--- 第 1 页 ---")); XCTAssertTrue(text.contains("--- 第 2 页 ---"))
        let blank = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100)).pdfData { $0.beginPage() }
        XCTAssertThrowsError(try PDFImport.text(blank, name: "scan.pdf"))
        XCTAssertThrowsError(try PDFImport.text(Data("broken".utf8), name: "bad.pdf"))
        XCTAssertThrowsError(try PDFImport.text(Data(repeating: 0, count: PDFImport.maxBytes + 1), name: "large.pdf"))
        let longText = (1...45).map { "段落标记\($0)END：" + String(repeating: "研究结果需要保留来源、公式和表格，中文段落跨页时不应遗漏。", count: 8) }.joined(separator: "\n\n")
        let markdown = """
        # 原生报告导出验收

        中文**“加粗引号”**、链接 [原始来源](https://example.com)，以及行内公式 $E=mc^2$。

        $$
        \\frac{a+b}{c}=\\sqrt{2}
        $$

        | 项目 | 第一组 | 第二组 | 第三组 | 第四组 | 最后一列 |
        | --- | --- | --- | --- | --- | --- |
        | 宽表格完整显示 | 12 | $x^2$ | 中文数据 | 2026 | 末列可见 |

        ```swift
        let message = "代码内容完整显示"
        print(message)
        ```

        \(longText)

        最终结束标记 FINISH-END。
        """
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = AppModel(root: root, isolated: true)
        let workspace = try SessionStore(root: root).workspace(app.session.id)
        _ = try workspace.write("outputs/原生报告导出验收.md", content: markdown)
        let data = try Data(contentsOf: app.exportPDF("outputs/原生报告导出验收.md"))
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(document.pageCount, 2)
        let extracted = document.string ?? ""
        for index in 1...45 { XCTAssertTrue(extracted.contains("段落标记\(index)END"), "missing paragraph \(index)") }
        XCTAssertTrue(extracted.contains("FINISH-END"))
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try data.write(to: directory.appendingPathComponent("report-preview.pdf"))
        let first = try XCTUnwrap(document.page(at: 0))
        try first.thumbnail(of: CGSize(width: 1190, height: 1684), for: .mediaBox).pngData()?.write(to: directory.appendingPathComponent("report-preview.png"))
    }

    @MainActor func testAsyncPDFProgressAndCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = AppModel(root: root, isolated: true)
        let workspace = try SessionStore(root: root).workspace(app.session.id)
        let text = (1...30).map { "段落\($0) " + String(repeating: "原文与公式需要完整保留。", count: 40) }.joined(separator: "\n\n")
        _ = try workspace.write("outputs/async.md", content: "# 分页测试\n\n" + text + "\n\nFINISH-ASYNC-END")
        var statuses: [String] = []
        let begin = ContinuousClock.now
        let url = try await app.exportPDFAsync("outputs/async.md") { statuses.append($0) }
        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertGreaterThan(document.pageCount, 3)
        XCTAssertTrue(document.string?.contains("FINISH-ASYNC-END") == true)
        XCTAssertTrue(statuses.contains { $0.contains("分页") }); XCTAssertTrue(statuses.contains { $0.contains("生成 PDF") })
        print("ASYNC_PDF pages=\(document.pageCount) elapsed=\(begin.duration(to: .now)) progressEvents=\(statuses.count)")
        var job: Task<URL, Error>?
        job = Task { try await app.exportPDFAsync("outputs/async.md") { if $0.contains("排版") { job?.cancel() } } }
        do { _ = try await job!.value; XCTFail("Cancelled export should not complete") } catch is CancellationError {}
        XCTAssertEqual(try workspace.list().filter { $0.path.hasSuffix(".pdf") }.count, 1)
    }

    @MainActor func testIndependentSourceReaders() async throws {
        let app = AppModel(isolated: true)
        try await app.browser.loadHTMLFixture("<html><body>研究工具页面保留</body></html>")
        try await app.readingBrowser.loadHTMLFixture("<html><body>用户阅读另外一个页面</body></html>")
        app.readingBrowser.cancel()
        let toolText = try await app.browser.view.evaluateJavaScript("document.body.innerText") as? String
        XCTAssertEqual(toolText, "研究工具页面保留")
        XCTAssertFalse(app.browser === app.readingBrowser)
    }

    func testLegacyStepCompatibility() throws {
        let raw = "{\"id\":\"00000000-0000-0000-0000-000000000001\",\"role\":\"tool\",\"text\":\"旧步骤\",\"success\":false}"
        let item = try JSONDecoder().decode(TranscriptItem.self, from: Data(raw.utf8))
        XCTAssertNil(item.toolName); XCTAssertNil(item.elapsedSeconds)
    }

    @MainActor func testSearchExtractionRejectsEmptyAndHandlesRedirects() async throws {
        let reader = WebReader()
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow })
        reader.view.frame = window.bounds; window.addSubview(reader.view)
        defer { reader.cancel(); reader.view.removeFromSuperview() }
        let url = "https://source.example/article?lang=中文"
        let encoded = Data(url.utf8).base64EncodedString()
        try await reader.loadHTMLFixture("<html><head><title>Search fixture</title></head><body><li class='b_algo'><h2><a href='https://www.bing.com/ck/a?u=a1\(encoded)'>Original source</a></h2><div class='b_caption'><p>Result snippet</p></div></li></body></html>")
        let script = WebReader.extractionScript.replacingOccurrences(of: "host=location.hostname", with: "host='www.bing.com'").replacingOccurrences(of: "location.pathname", with: "'/search'")
        let evaluated = try await reader.view.evaluateJavaScript(script)
        let raw = try XCTUnwrap(evaluated as? String)
        let page = try JSONValue(json: raw)
        XCTAssertEqual(page["results"].array.count, 1); XCTAssertEqual(page["results"].array[0]["url"].string, url)
        try await reader.loadHTMLFixture("<html><body><form id='challenge-form'></form><a href='https://other.example'>Not a search result</a></body></html>")
        let blockedEvaluation = try await reader.view.evaluateJavaScript(script)
        let blocked = try XCTUnwrap(blockedEvaluation as? String)
        let value = try JSONValue(json: blocked)
        XCTAssertEqual(value["challenge"], .bool(true)); XCTAssertTrue(value["results"].array.isEmpty)
    }
}
