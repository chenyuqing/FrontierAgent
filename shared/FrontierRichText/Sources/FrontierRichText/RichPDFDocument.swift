#if os(iOS)
import UIKit
import PDFKit
import SwiftMath

/// TextKit paginates selectable text; native formula/table attachments stay within margins.
@MainActor public enum RichPDFDocument {
    private static let width: CGFloat = 523
    private static let height: CGFloat = 730
    public static func data(markdown: String, title: String) throws -> Data {
        guard markdown.count <= 100_000 else { throw NSError(domain: "FA.PDF", code: 3, userInfo: [NSLocalizedDescriptionKey: "报告超过 10 万字符，请分段导出 PDF 或分享 Markdown 原文"]) }
        let text = NSMutableAttributedString(string: "")
        for block in RichParser.parse(markdown) {
            try append(block, to: text)
        }
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 4; paragraph.lineBreakMode = .byWordWrapping
        text.addAttributes([.paragraphStyle: paragraph, .foregroundColor: UIColor.black], range: NSRange(location: 0, length: text.length))
        let storage = NSTextStorage(attributedString: text), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var containers: [NSTextContainer] = [], ranges: [NSRange] = []
        repeat {
            let container = NSTextContainer(size: CGSize(width: width, height: height)); container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let range = layout.glyphRange(for: container)
            guard range.length > 0 || text.length == 0 else { throw NSError(domain: "FA.PDF", code: 1, userInfo: [NSLocalizedDescriptionKey: "报告有无法排版的内容，请导出 Markdown 原文"]) }
            containers.append(container); ranges.append(range)
            guard containers.count <= 200 else { throw NSError(domain: "FA.PDF", code: 2, userInfo: [NSLocalizedDescriptionKey: "报告超过 200 页，请分段导出"]) }
        } while NSMaxRange(ranges.last!) < layout.numberOfGlyphs
        let format = UIGraphicsPDFRendererFormat(); format.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Frontier Agent"]
        return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842), format: format).pdfData { context in
            for (index, range) in ranges.enumerated() {
                context.beginPage()
                ("FA · " + title.prefix(60)).draw(in: CGRect(x: 36, y: 22, width: width, height: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray])
                layout.drawBackground(forGlyphRange: range, at: CGPoint(x: 36, y: 58))
                layout.drawGlyphs(forGlyphRange: range, at: CGPoint(x: 36, y: 58))
                "\(index + 1) / \(ranges.count)".draw(at: CGPoint(x: 280, y: 810), withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray])
            }
        }
    }
    private static func append(_ block: RichBlock, to text: NSMutableAttributedString) throws {
            switch block.kind {
            case .table:
                for (index, row) in block.rows.enumerated() { text.append(attachment(try tableRow(row, header: index == 0))); text.append(NSAttributedString(string: "\n")) }
            case .math: text.append(inline(block.text, size: 17, formulaOnly: true)); text.append(NSAttributedString(string: "\n\n"))
            case .rule: text.append(NSAttributedString(string: "────────────────────────────\n", attributes: [.foregroundColor: UIColor.lightGray]))
            default:
                let size: CGFloat
                let prefix: String
                switch block.kind {
                case .heading(let level): size = level == 1 ? 22 : level == 2 ? 18 : 15; prefix = ""
                case .bullet(let marker, _): size = 13; prefix = marker + " "
                case .quote: size = 13; prefix = "▎ "
                default: size = 13; prefix = ""
                }
                let value: NSMutableAttributedString
                if case .code = block.kind { value = NSMutableAttributedString(string: block.text, attributes: [.font: UIFont.monospacedSystemFont(ofSize: 11, weight: .regular)]) }
                else { value = inline(prefix + block.text, size: size) }
                if case .heading = block.kind { value.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: size), range: NSRange(location: 0, length: value.length)) }
                value.append(NSAttributedString(string: "\n\n")); text.append(value)
            }
    }
    /// Keep UIKit layout on its actor while yielding between blocks, rows and pages.
    public static func dataAsync(markdown: String, title: String, progress: @escaping @MainActor (String) -> Void = { _ in }) async throws -> Data {
        guard markdown.count <= 100_000 else { throw NSError(domain: "FA.PDF", code: 3, userInfo: [NSLocalizedDescriptionKey: "报告超过 10 万字符，请分段导出"]) }
        progress("正在解析报告…")
        let blocks = await Task.detached(priority: .userInitiated) { RichParser.parse(markdown) }.value
        let text = NSMutableAttributedString(string: "")
        for (index, block) in blocks.enumerated() {
            try Task.checkCancellation()
            progress("正在排版 \(index + 1)/\(blocks.count) 段")
            if case .table = block.kind {
                for (rowIndex, row) in block.rows.enumerated() {
                    try Task.checkCancellation()
                    text.append(attachment(try tableRow(row, header: rowIndex == 0))); text.append(NSAttributedString(string: "\n"))
                    await Task.yield()
                }
            } else { try append(block, to: text) }
            await Task.yield()
        }
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 4; paragraph.lineBreakMode = .byWordWrapping
        text.addAttributes([.paragraphStyle: paragraph, .foregroundColor: UIColor.black], range: NSRange(location: 0, length: text.length))
        let storage = NSTextStorage(attributedString: text), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var ranges: [NSRange] = []
        repeat {
            try Task.checkCancellation()
            let container = NSTextContainer(size: CGSize(width: width, height: height)); container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let range = layout.glyphRange(for: container)
            guard range.length > 0 || text.length == 0 else { throw NSError(domain: "FA.PDF", code: 1, userInfo: [NSLocalizedDescriptionKey: "内容无法排版，请导出原文"]) }
            ranges.append(range)
            guard ranges.count <= 200 else { throw NSError(domain: "FA.PDF", code: 2, userInfo: [NSLocalizedDescriptionKey: "报告超过 200 页，请分段导出"]) }
            progress("正在分页 · \(ranges.count) 页"); await Task.yield()
        } while NSMaxRange(ranges.last!) < layout.numberOfGlyphs
        let document = PDFDocument()
        document.documentAttributes = [PDFDocumentAttribute.titleAttribute: title, PDFDocumentAttribute.creatorAttribute: "Frontier Agent"]
        for (index, range) in ranges.enumerated() {
            try Task.checkCancellation()
            progress("正在生成 PDF · \(index + 1)/\(ranges.count) 页")
            let pageData = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { context in
                context.beginPage()
                ("FA · " + title.prefix(60)).draw(in: CGRect(x: 36, y: 22, width: width, height: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray])
                layout.drawBackground(forGlyphRange: range, at: CGPoint(x: 36, y: 58))
                layout.drawGlyphs(forGlyphRange: range, at: CGPoint(x: 36, y: 58))
                "\(index + 1) / \(ranges.count)".draw(at: CGPoint(x: 280, y: 810), withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray])
            }
            guard let page = PDFDocument(data: pageData)?.page(at: 0) else { throw NSError(domain: "FA.PDF", code: 5) }
            document.insert(page, at: index)
            await Task.yield()
        }
        try Task.checkCancellation()
        guard let result = document.dataRepresentation() else { throw NSError(domain: "FA.PDF", code: 5) }
        return result
    }
    private static func inline(_ source: String, size: CGFloat, formulaOnly: Bool = false) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(string: "")
        if formulaOnly, let image = formula(source, size: size) { return NSMutableAttributedString(attributedString: attachment(image)) }
        for part in RichInline.parse(source) {
            switch part.kind {
            case .math:
                if let image = formula(part.text, size: size) { result.append(attachment(image)) }
                else { result.append(NSAttributedString(string: part.text, attributes: [.font: UIFont.monospacedSystemFont(ofSize: size, weight: .regular)])) }
            case .code: result.append(NSAttributedString(string: part.text, attributes: [.font: UIFont.monospacedSystemFont(ofSize: size, weight: .regular)]))
            case .text:
                let attributed = RichEmphasis.attributed(part.text)
                for run in attributed.runs {
                    let intent = run.inlinePresentationIntent ?? []
                    var traits: UIFontDescriptor.SymbolicTraits = []
                    if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
                    if intent.contains(.emphasized) { traits.insert(.traitItalic) }
                    let base = UIFont.systemFont(ofSize: size)
                    let font = base.fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: size) } ?? base
                    var attributes: [NSAttributedString.Key: Any] = [.font: font]
                    if let link = run.link { attributes[.link] = link }
                    result.append(NSAttributedString(string: String(attributed[run.range].characters), attributes: attributes))
                }
            }
        }
        return result
    }
    private static func attachment(_ image: UIImage) -> NSAttributedString {
        let value = NSTextAttachment(); value.image = image
        let scale = min(1, width / image.size.width, (height - 20) / image.size.height)
        value.bounds = CGRect(x: 0, y: -2, width: image.size.width * scale, height: image.size.height * scale)
        return NSAttributedString(attachment: value)
    }
    private static func formula(_ source: String, size: CGFloat) -> UIImage? {
        guard source.count <= 6000 else { return nil }
        let label = MTMathUILabel(); label.fontSize = size; label.textColor = .black; label.latex = source
        let measured = label.intrinsicContentSize
        guard label.error == nil, measured.width > 0, measured.height > 0, measured.width < 12000, measured.height < 4000 else { return nil }
        label.frame = CGRect(origin: .zero, size: measured); label.layoutIfNeeded()
        return UIGraphicsImageRenderer(size: measured).image { context in
            context.cgContext.translateBy(x: 0, y: measured.height); context.cgContext.scaleBy(x: 1, y: -1); label.draw(label.bounds)
        }
    }
    private static func tableRow(_ cells: [String], header: Bool) throws -> UIImage {
        guard cells.count <= 16, cells.allSatisfy({ $0.count <= 4000 }) else { throw NSError(domain: "FA.PDF", code: 4, userInfo: [NSLocalizedDescriptionKey: "表格过大，请拆分表格或导出 Markdown 原文"]) }
        let count = max(1, cells.count), cellWidth = max(110, width / CGFloat(count))
        let values = cells.map { inline($0, size: 12) }
        if header { for value in values { value.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 12), range: NSRange(location: 0, length: value.length)) } }
        let heights = values.map { $0.boundingRect(with: CGSize(width: cellWidth - 16, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height }
        let rowHeight = max(30, (heights.max() ?? 16) + 16)
        guard rowHeight < 1900 else { throw NSError(domain: "FA.PDF", code: 4, userInfo: [NSLocalizedDescriptionKey: "表格单元格过长，请拆分表格或导出 Markdown 原文"]) }
        return UIGraphicsImageRenderer(size: CGSize(width: cellWidth * CGFloat(count), height: rowHeight)).image { context in
            (header ? UIColor(white: 0.93, alpha: 1) : .white).setFill(); context.fill(CGRect(x: 0, y: 0, width: cellWidth * CGFloat(count), height: rowHeight))
            for (index, value) in values.enumerated() {
                let rect = CGRect(x: CGFloat(index) * cellWidth, y: 0, width: cellWidth, height: rowHeight)
                UIColor.lightGray.setStroke(); context.cgContext.stroke(rect, width: 0.5)
                value.draw(with: rect.insetBy(dx: 8, dy: 8), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
        }
    }
}
#endif
