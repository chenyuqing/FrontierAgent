import SwiftUI
import SwiftMath
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Native Markdown and math. No web view, remote scripts or HTML execution.
public struct RichMarkdownView: View {
    public let text: String
    public var size: Double
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric private var dynamicScale = 1.0
    public init(_ text: String, size: Double = 16) { self.text = text; self.size = size }
    public var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(RichParser.parse(text)) { block in
                switch block.kind {
                case .paragraph: inline(block.text).lineSpacing(5)
                case .heading(let n): inline(block.text).font(.system(size: fontSize + (n == 1 ? 8 : n == 2 ? 4 : 1), weight: .bold)).padding(.top, 5)
                case .bullet(let marker, let indent): HStack(alignment: .firstTextBaseline, spacing: 10) { Text(marker); inline(block.text).frame(maxWidth: .infinity, alignment: .leading) }.padding(.leading, CGFloat(indent * 4))
                case .quote: HStack { Rectangle().fill(.secondary.opacity(0.35)).frame(width: 3); inline(block.text).foregroundStyle(.secondary) }.fixedSize(horizontal: false, vertical: true)
                case .rule: Divider()
                case .code(let language):
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text(language.isEmpty ? "代码" : language).font(.caption); Spacer(); copy(block.text) }
                        ScrollView(.horizontal) { Text(block.text).font(.system(size: fontSize - 1, design: .monospaced)).fixedSize(horizontal: true, vertical: false) }
                    }.padding(12).background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                case .math:
                    HStack(alignment: .top) {
                        ScrollView(.horizontal) { formula(block.text, display: true).padding(.vertical, 6).fixedSize() }
                        copy(block.text)
                    }
                case .table: table(block)
                }
            }
        }.font(.system(size: fontSize)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
    }
    private var fontSize: Double { size * dynamicScale }
    private func copy(_ source: String) -> some View {
        Button {
            #if os(iOS)
            UIPasteboard.general.string = source
            #else
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(source, forType: .string)
            #endif
        } label: { Image(systemName: "doc.on.doc").font(.caption) }.buttonStyle(.plain).accessibilityLabel("复制原文")
    }
    @MainActor private func formula(_ source: String, display: Bool) -> Text {
        guard source.count <= 6000 else { return Text(source) }
        let label = MTMathUILabel()
        label.fontSize = fontSize + (display ? 3 : 0); label.labelMode = display ? .display : .text
        label.textColor = scheme == .dark ? .white : .black
        label.latex = source
        guard label.error == nil else { return Text(source).font(.system(size: fontSize, design: .monospaced)) }
        #if os(iOS)
        let measured = label.intrinsicContentSize
        #else
        let measured = label.fittingSize
        #endif
        guard measured.width > 0, measured.height > 0, measured.width < 12000, measured.height < 4000 else { return Text(source) }
        label.frame = CGRect(origin: .zero, size: measured)
        #if os(iOS)
        label.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(size: measured).image { context in
            // SwiftMath draws in bottom-left coordinates; a layer snapshot loses its geometry flip.
            context.cgContext.translateBy(x: 0, y: measured.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            label.draw(label.bounds)
        }
        return Text(Image(uiImage: image)).baselineOffset(display ? 0 : -max(2, (measured.height - fontSize) / 2))
        #else
        label.layoutSubtreeIfNeeded()
        let image = NSImage(size: measured)
        image.lockFocus(); label.draw(label.bounds); image.unlockFocus()
        return Text(Image(nsImage: image)).baselineOffset(display ? 0 : -max(2, (measured.height - fontSize) / 2))
        #endif
    }
    private func inline(_ source: String) -> Text {
        RichInline.parse(source).reduce(Text("")) { result, part in
            switch part.kind {
            case .code: return result + Text(part.text).font(.system(size: fontSize - 1, design: .monospaced))
            case .math: return result + formula(part.text, display: false)
            case .text:
                let linked = part.text.replacingOccurrences(of: #"\[(S[0-9]+)\](?!\()"#, with: "[$1](fa-source://$1)", options: .regularExpression)
                let value = (try? AttributedString(markdown: linked, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(part.text)
                return result + Text(value)
            }
        }
    }
    private func table(_ block: RichBlock) -> some View {
        let widths = (0..<block.alignment.count).map { col in
            CGFloat(min(280, max(140, block.rows.map { $0[col].count * 9 + 28 }.max() ?? 140)))
        }
        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(block.rows.enumerated()), id: \.offset) { index, row in
                    EqualTableRow(widths: widths) {
                        ForEach(0..<block.alignment.count, id: \.self) { col in
                            let align: Alignment = block.alignment[col] == 1 ? .trailing : block.alignment[col] == 0 ? .center : .leading
                            inline(row[col].isEmpty ? " " : row[col]).fontWeight(index == 0 ? .semibold : .regular)
                                .multilineTextAlignment(block.alignment[col] == 1 ? .trailing : block.alignment[col] == 0 ? .center : .leading)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: align).padding(11)
                        }
                    }.background(index == 0 ? Color.secondary.opacity(0.12) : index % 2 == 0 ? Color.secondary.opacity(0.04) : .clear)
                        .overlay(alignment: .bottom) { Rectangle().fill(.secondary.opacity(0.18)).frame(height: 0.5) }
                }
            }.overlay(Rectangle().stroke(.secondary.opacity(0.18), lineWidth: 0.5))
        }.accessibilityLabel("表格，可横向滚动查看所有列")
    }
}

private struct EqualTableRow: Layout {
    let widths: [CGFloat]
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let heights = subviews.enumerated().map { i, view in
            view.sizeThatFits(.init(width: widths[i], height: nil)).height
        }
        return .init(width: widths.reduce(0, +), height: heights.max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (i, view) in subviews.enumerated() {
            view.place(at: .init(x: x, y: bounds.minY), anchor: .topLeading,
                proposal: .init(width: widths[i], height: bounds.height))
            x += widths[i]
        }
    }
}
