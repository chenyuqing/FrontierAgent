import Foundation

public struct RichBlock: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case paragraph, heading(Int), bullet(String, Int), quote, code(String), table, math, rule }
    public var id: Int
    public var kind: Kind
    public var text: String
    public var rows: [[String]] = []
    public var alignment: [Int] = [] // -1 left, 0 center, 1 right
}
public enum RichParser {
    public static func cells(_ line: String) -> [String] {
        let chars = Array(line.trimmingCharacters(in: .whitespaces)); var values: [String] = []; var cell = ""
        var i = chars.first == "|" ? 1 : 0
        while i < chars.count {
            if let span = RichInline.span(chars, at: i) {
                cell += String(chars[i..<span.end]); i = span.end; continue
            }
            let c = chars[i]
            if c == "\\", i + 1 < chars.count { cell.append(c); cell.append(chars[i+1]); i += 2; continue }
            if c == "|" { values.append(cell.trimmingCharacters(in: .whitespaces)); cell = "" }
            else { cell.append(c) }
            i += 1
        }
        if chars.last != "|" || !cell.isEmpty { values.append(cell.trimmingCharacters(in: .whitespaces)) }
        return values
    }
    public static func separator(_ line: String) -> [Int]? {
        let values = cells(line)
        guard line.contains("|"), !values.isEmpty, values.allSatisfy({ $0.range(of: #"^:?-{3,}:?$"#, options: .regularExpression) != nil }) else { return nil }
        return values.map { $0.hasSuffix(":") ? ($0.hasPrefix(":") ? 0 : 1) : -1 }
    }
    public static func parse(_ source: String) -> [RichBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var out: [RichBlock] = [], i = 0
        func add(_ kind: RichBlock.Kind, _ text: String, rows: [[String]] = [], alignment: [Int] = []) {
            out.append(.init(id: out.count, kind: kind, text: text, rows: rows, alignment: alignment))
        }
        func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
        func blockStart(_ n: Int) -> Bool {
            let s = trim(lines[n])
            return s.isEmpty || s.hasPrefix("#") || s.hasPrefix(">") || s.hasPrefix("```") || s.hasPrefix("~~~") || s.hasPrefix("$$") || s.hasPrefix("\\[") || s.range(of: #"^([-+*]|\d+[.)])\s+|^([-*_])\1{2,}$"#, options: .regularExpression) != nil || (n+1 < lines.count && separator(lines[n+1]) != nil)
        }
        while i < lines.count {
            let raw = lines[i], s = trim(raw)
            if s.isEmpty { i += 1; continue }
            if s.hasPrefix("```") || s.hasPrefix("~~~") {
                let char = s.first!, length = s.prefix { $0 == char }.count
                let language = trim(String(s.dropFirst(length))); i += 1; var body: [String] = []
                while i < lines.count {
                    let next = trim(lines[i]); let run = next.prefix { $0 == char }.count
                    if run >= length && trim(String(next.dropFirst(run))).isEmpty { i += 1; break }
                    body.append(lines[i]); i += 1
                }
                add(.code(language), body.joined(separator: "\n")); continue
            }
            if s.hasPrefix("$$") || s.hasPrefix("\\[") {
                let end = s.hasPrefix("$$") ? "$$" : "\\]"
                var body = String(s.dropFirst(2)); i += 1
                while !body.contains(end) && i < lines.count { body += "\n" + lines[i]; i += 1 }
                if let range = body.range(of: end) {
                    add(.math, String(body[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
                    let tail = trim(String(body[range.upperBound...])); if !tail.isEmpty { add(.paragraph, tail) }
                } else { add(.paragraph, String(s.prefix(2)) + body) }
                continue
            }
            if i+1 < lines.count, let alignment = separator(lines[i+1]), cells(s).count == alignment.count {
                let columns = alignment.count; var rows = [cells(s)]; i += 2
                while i < lines.count && lines[i].contains("|") && !trim(lines[i]).isEmpty {
                    var row = Array(cells(lines[i]).prefix(columns)); while row.count < columns { row.append("") }
                    rows.append(row); i += 1
                }
                add(.table, "", rows: rows, alignment: alignment); continue
            }
            let hashes = s.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), s.dropFirst(hashes).first == " " { add(.heading(hashes), trim(String(s.dropFirst(hashes)))); i += 1; continue }
            if s.range(of: #"^([-*_])\1{2,}$"#, options: .regularExpression) != nil { add(.rule, ""); i += 1; continue }
            if s.hasPrefix(">") { add(.quote, trim(String(s.dropFirst()))); i += 1; continue }
            if let range = s.range(of: #"^([-+*]|\d+[.)])\s+"#, options: .regularExpression) {
                let marker = trim(String(s[range])); let indent = min(raw.prefix { $0 == " " }.count, 12)
                add(.bullet(["-", "+", "*"].contains(marker) ? "•" : marker, indent), String(s[range.upperBound...])); i += 1; continue
            }
            var paragraph = raw; i += 1
            while i < lines.count && !blockStart(i) { paragraph += "\n" + lines[i]; i += 1 }
            add(.paragraph, paragraph)
        }
        return out
    }
}

public struct RichInline: Equatable {
    public enum Kind: Equatable, Sendable { case text, math, code }
    public var kind: Kind; public var text: String
    // Share delimiter recognition with tables: an unmatched currency sign must not hide a column.
    static func span(_ a: [Character], at i: Int) -> (kind: Kind, start: Int, end: Int, close: Int)? {
        if a[i] == "`" {
            var n = 1; while i+n < a.count && a[i+n] == "`" { n += 1 }
            var j = i+n
            while j < a.count {
                if a[j] == "`" {
                    var run = 1; while j+run < a.count && a[j+run] == "`" { run += 1 }
                    if run == n { return (.code, i+n, j+n, j) }
                    j += run
                } else { j += 1 }
            }
            return nil
        }
        let slash = a[i] == "\\" && i+1 < a.count && a[i+1] == "("
        let dollar = a[i] == "$" && i+1 < a.count && !a[i+1].isWhitespace && a[i+1] != "$"
        guard slash || dollar else { return nil }
        let n = slash ? 2 : 1; var j = i+n
        while j < a.count && a[j] != "\n" {
            let closing = slash ? (a[j] == "\\" && j+1 < a.count && a[j+1] == ")") : a[j] == "$"
            if closing {
                guard j > i+n, !a[j-1].isWhitespace, slash || j+1 == a.count || !a[j+1].isNumber else { return nil }
                return (.math, i+n, j+n, j)
            }
            j += a[j] == "\\" && j+1 < a.count ? 2 : 1
        }
        return nil
    }
    public static func parse(_ source: String) -> [RichInline] {
        let a = Array(source); var out: [RichInline] = [], buffer = "", i = 0
        func flush() { if !buffer.isEmpty { out.append(.init(kind: .text, text: buffer)); buffer = "" } }
        while i < a.count {
            if let part = span(a, at: i) {
                flush(); out.append(.init(kind: part.kind, text: String(a[part.start..<part.close]))); i = part.end; continue
            }
            if a[i] == "\\", i+1 < a.count {
                if a[i+1] == "(" || a[i+1] == "[" {
                    flush(); out.append(.init(kind: .code, text: String(a[i...]))); break
                }
                buffer.append(a[i]); buffer.append(a[i+1]); i += 2; continue
            }
            buffer.append(a[i]); i += 1
        }
        flush(); return out
    }
}
