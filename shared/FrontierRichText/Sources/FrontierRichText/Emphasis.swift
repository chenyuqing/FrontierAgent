import Foundation

public enum RichEmphasis {
    /// Foundation's CommonMark flanking rules reject 中文**“引号”**正文.
    /// Protect explicit strong pairs while it parses links and other styles, then
    /// apply native strong attributes. Escaped, unmatched and triple markers stay intact.
    public static func attributed(_ source: String) -> AttributedString {
        let chars = Array(source)
        let nonce = "\u{E000}" + UUID().uuidString + "\u{E001}"
        var prepared = "", markers: [(String, String)] = [], i = 0
        func pair(_ p: Int) -> Bool {
            p + 1 < chars.count && chars[p] == "*" && chars[p + 1] == "*"
                && (p == 0 || chars[p - 1] != "*") && (p + 2 == chars.count || chars[p + 2] != "*")
        }
        while i < chars.count {
            if let span = RichInline.span(chars, at: i) {
                prepared += String(chars[i..<span.end]); i = span.end; continue
            }
            if chars[i] == "\\", i + 1 < chars.count {
                prepared += String(chars[i...i + 1]); i += 2; continue
            }
            if pair(i), i + 2 < chars.count, !chars[i + 2].isWhitespace {
                var end = i + 2
                while end < chars.count {
                    if chars[end] == "\\", end + 1 < chars.count { end += 2; continue }
                    if let span = RichInline.span(chars, at: end) { end = span.end; continue }
                    if pair(end) { break }
                    end += 1
                }
                if end < chars.count, end > i + 2, !chars[end - 1].isWhitespace {
                    let open = nonce + "o\(markers.count)", close = nonce + "c\(markers.count)"
                    markers.append((open, close))
                    prepared += open + String(chars[i + 2..<end]) + close
                    i = end + 2; continue
                }
            }
            prepared.append(chars[i]); i += 1
        }
        var value = (try? AttributedString(markdown: prepared, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(prepared)
        for (open, close) in markers {
            guard let start = value.range(of: open), let end = value.range(of: close), start.upperBound <= end.lowerBound else { continue }
            let runs = value[start.upperBound..<end.lowerBound].runs.map { ($0.range, $0.inlinePresentationIntent) }
            for (range, intent) in runs { value[range].inlinePresentationIntent = (intent ?? []).union(.stronglyEmphasized) }
            value.removeSubrange(end)
            if let start = value.range(of: open) { value.removeSubrange(start) }
        }
        return value
    }
}
