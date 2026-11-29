import Foundation
import FrontierRichText

var checks = 0
@MainActor func expect(_ ok: Bool, _ label: String) {
    precondition(ok, label); checks += 1
}
let rows = RichParser.cells(#"| A\|B | `x|y` | $|x|$ |"#)
expect(rows.count == 3, "pipes in escapes, code and math do not split cells")
expect(rows[0] == #"A\|B"#, "preserve escaped original")
expect(RichParser.cells(#"| A | \(|x|\) | B |"#).count == 3, "parenthesized math pipes")
let table = RichParser.parse("| 名称 | 数值 |\n| :--- | ---: |\n| 单格 |\n| A | B | C |")
expect(table.count == 1, "one table")
expect(table[0].rows == [["名称", "数值"], ["单格", ""], ["A", "B"]], "rectangular table")
expect(table[0].alignment == [-1, 1], "column alignment")
let math = RichParser.parse("正文\n\\[\n\\frac{a}{b}\n\\]\n结尾")
expect(math.count == 3 && math[1].kind == .math, "multiline display math")
expect(math[1].text == #"\frac{a}{b}"#, "latex slashes retained")
expect(RichParser.parse("$$x^2$$")[0].kind == .math, "same line display")
expect(RichParser.parse("$$unfinished")[0].kind == .paragraph, "partial stream stays visible")
let inline = RichInline.parse(#"文字 $x^2$，\(\alpha\)，`$raw$` 和 \$20"#)
expect(inline.filter { $0.kind == .math }.map(\.text) == ["x^2", #"\alpha"#], "inline math delimiters")
expect(inline.contains { $0.kind == .code && $0.text == "$raw$" }, "code preserved")
expect(RichInline.parse("$20 and $30").allSatisfy { $0.kind != .math }, "currency stays literal")
let fenced = RichParser.parse("````md\n```\n$$raw$$\n````")
expect(fenced.count == 1 && fenced[0].text == "```\n$$raw$$", "long code fence")
expect(RichParser.cells("| Price | $20 | $30 |").count == 3, "currency must not merge columns")
expect(RichParser.cells("| `unclosed | $unfinished | end |").count == 3, "unclosed spans must not merge columns")
expect(RichInline.parse("$2$").first?.kind == .math, "numeric math")
expect(RichInline.parse("$20-$30").allSatisfy { $0.kind != .math }, "currency range")
expect(RichInline.parse(#"\(\frac{a}"#).first?.text == #"\(\frac{a}"#, "partial math keeps backslashes")
expect(RichInline.parse("``x`y``").first?.text == "x`y", "exact inline code delimiter")
for sample in ["表示**“需要”**时", "表示**\"需要\"**时", "这是**「需要」**的意思", "**“需要”**", "**普通加粗**"] {
    let rendered = RichEmphasis.attributed(sample)
    expect(!String(rendered.characters).contains("**"), "quoted strong markers hidden: \(sample)")
    expect(rendered.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }, "quoted strong has bold attributes")
}
let strongLink = RichEmphasis.attributed("查看[**“需要”**](https://example.com)，**含*斜体*的文字**")
expect(strongLink.runs.contains { $0.link != nil && $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }, "strong link preserves link")
expect(strongLink.runs.contains { $0.inlinePresentationIntent?.contains([.stronglyEmphasized, .emphasized]) == true }, "nested italic preserved")
let escaped = RichEmphasis.attributed(#"\*\*“原样”\*\* 与 **“加粗”**"#)
expect(String(escaped.characters) == "**“原样”** 与 “加粗”", "escaped markers remain literal alongside strong")
expect(RichEmphasis.attributed("尚未完成**“需要").characters.elementsEqual("尚未完成**“需要"), "incomplete streamed strong preserved")
expect(RichEmphasis.attributed("***粗斜体***").runs.contains { $0.inlinePresentationIntent?.contains([.stronglyEmphasized, .emphasized]) == true }, "triple markers retain Markdown meaning")
expect(RichInline.parse(#"`**“代码”**`"#).first?.text == "**“代码”**", "quoted strong stays literal in code")
print("PASS: \(checks) rich text parser checks")

#if os(macOS)
import SwiftUI
import AppKit
if CommandLine.arguments.contains("--snapshot") {
    let output = CommandLine.arguments.last!
    let sample = #"""
    # 数学与表格 · 显示检查
    行内公式 $E=mc^2$，以及 \(\alpha+\beta\)，应与文字连续显示。

    $$
    x = \frac{-b \pm \sqrt{b^2-4ac}}{2a}
    $$

    \[
    \sum_{i=1}^{n}i=\frac{n(n+1)}{2}
    \]

    | 项目 | 数值 | 说明 |
    | :--- | ---: | :---: |
    | 分式 | $\frac{1}{2}$ | 同列对齐 |
    | `x|y` | 12.5 | 转义 A\|B |
    | 缺列 | |

    ```python
    value = '$literal$'
    print(value)
    ```

    - 支持 **加粗**、*斜体* 和 [来源](https://example.com)
    - 未完成的公式保留原文：$unfinished
    """#
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let host = NSHostingView(rootView: RichMarkdownView(sample).padding(24).frame(width: 720).background(.white).environment(\.colorScheme, .light))
    let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 720, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host; window.makeKeyAndOrderFront(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        host.layoutSubtreeIfNeeded()
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
        }
        exit(0)
    }
    app.run()
}
#endif
