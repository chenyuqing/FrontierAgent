import SwiftUI
import FrontierCore

struct MarkdownBlock: Identifiable {
    enum Kind { case paragraph, heading(Int), bullet(String), quote, code(String), table, rule }
    var id: Int; var kind: Kind; var text: String; var rows: [[String]] = []
}
enum MarkdownParser {
    static func parse(_ markdown: String) -> [MarkdownBlock] {
        let lines = markdown.components(separatedBy: .newlines)
        var blocks: [MarkdownBlock] = []; var index = 0
        func add(_ kind: MarkdownBlock.Kind, _ text: String, rows: [[String]] = []) { blocks.append(MarkdownBlock(id: blocks.count, kind: kind, text: text, rows: rows)) }
        func cells(_ line: String) -> [String] { line.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map(\.trimmed) }
        func tableSeparator(_ line: String) -> Bool {
            let values = cells(line); return line.contains("|") && !values.isEmpty && values.allSatisfy { !$0.isEmpty && $0.contains("-") && $0.allSatisfy { "-: ".contains($0) } }
        }
        while index < lines.count {
            let line = lines[index], trimmed = line.trimmed
            if trimmed.isEmpty { index += 1; continue }
            if trimmed.hasPrefix("```") {
                let language = String(trimmed.dropFirst(3)); index += 1; var code: [String] = []
                while index < lines.count && !lines[index].trimmed.hasPrefix("```") { code.append(lines[index]); index += 1 }
                if index < lines.count { index += 1 }; add(.code(language), code.joined(separator: "\n")); continue
            }
            if index + 1 < lines.count && line.contains("|") && tableSeparator(lines[index + 1]) {
                var rows = [cells(line)]; index += 2
                while index < lines.count && lines[index].contains("|") && !lines[index].trimmed.isEmpty { rows.append(cells(lines[index])); index += 1 }
                add(.table, "", rows: rows); continue
            }
            let hashes = trimmed.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " { add(.heading(hashes), String(trimmed.dropFirst(hashes)).trimmed) }
            else if ["---", "***", "___"].contains(trimmed) { add(.rule, "") }
            else if trimmed.hasPrefix(">") { add(.quote, String(trimmed.dropFirst()).trimmed) }
            else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") { add(.bullet("•"), String(trimmed.dropFirst(2))) }
            else if let range = trimmed.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) { add(.bullet(String(trimmed[range]).trimmed), String(trimmed[range.upperBound...])) }
            else {
                var paragraph = line; index += 1
                while index < lines.count {
                    let next = lines[index].trimmed
                    if next.isEmpty || next.hasPrefix("#") || next.hasPrefix("```") || next.hasPrefix(">") || next.hasPrefix("- ") || next.hasPrefix("* ") || next.range(of: #"^\d+[.)]\s"#, options: .regularExpression) != nil || (index + 1 < lines.count && tableSeparator(lines[index + 1])) { break }
                    paragraph += "\n" + lines[index]; index += 1
                }
                add(.paragraph, paragraph); continue
            }
            index += 1
        }
        return blocks
    }
    static func inline(_ value: String) -> AttributedString {
        let linked = value.replacingOccurrences(of: #"\[(S[0-9]+)\](?!\()"#, with: "[$1](fa-source://$1)", options: .regularExpression)
        return (try? AttributedString(markdown: linked, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value)
    }
}
struct MarkdownView: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            ForEach(MarkdownParser.parse(text)) { block in
                switch block.kind {
                case .paragraph: inline(block.text).lineSpacing(5)
                case .heading(let level): inline(block.text).font(level <= 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline).padding(.top, 8)
                case .bullet(let bullet): HStack(alignment: .firstTextBaseline, spacing: 10) { Text(bullet).foregroundStyle(.secondary); inline(block.text).frame(maxWidth: .infinity, alignment: .leading) }
                case .quote: HStack(alignment: .top, spacing: 12) { RoundedRectangle(cornerRadius: 2).fill(FAStyle.accent.opacity(0.45)).frame(width: 3); inline(block.text).foregroundStyle(.secondary).padding(.vertical, 4) }.fixedSize(horizontal: false, vertical: true)
                case .rule: Divider()
                case .code(let language):
                    VStack(alignment: .leading, spacing: 8) {
                        if !language.isEmpty { Text(language.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
                        ScrollView(.horizontal) { Text(block.text).font(.system(.callout, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: true, vertical: false) }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(FAStyle.fill, in: RoundedRectangle(cornerRadius: 12))
                case .table: table(block.rows)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
    }
    private func inline(_ text: String) -> Text { Text(MarkdownParser.inline(text)) }
    private func table(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { row in
                    GridRow {
                        ForEach(0..<(rows.map(\.count).max() ?? 0), id: \.self) { col in
                            inline(col < row.element.count ? row.element[col] : "")
                                .font(row.offset == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                .frame(width: 170, alignment: .leading).padding(12)
                        }
                    }.background(row.offset == 0 ? FAStyle.fill : Color.clear)
                    Divider().gridCellColumns(rows.map(\.count).max() ?? 1)
                }
            }.background(FAStyle.card, in: RoundedRectangle(cornerRadius: 10))
        }.accessibilityLabel("表格，可横向滚动查看所有列")
    }
}
enum FAStyle {
    static let accent = Color(red: 0.72, green: 0.29, blue: 0.16)
    #if os(iOS)
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let fill = Color(uiColor: .tertiarySystemFill)
    #else
    static let background = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let fill = Color(nsColor: .quaternaryLabelColor).opacity(0.18)
    #endif
}
