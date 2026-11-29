import SwiftUI

/// Renders a unified diff with per-line colouring.
///
/// Drawn natively rather than through a syntax-highlighting library: the input is
/// already unified-diff text, and the only styling that matters is which lines
/// were added, removed, or are hunk headers.
struct DiffView: View {
    let text: String
    let scale: Double

    /// Longest diff rendered in full. A generated file can produce thousands of
    /// lines, and every one becomes a view — past this the tail is summarised.
    private static let maximumLines = 400

    private var lines: [Substring] {
        text.split(separator: "\n", omittingEmptySubsequences: false)
    }

    var body: some View {
        let all = lines
        let shown = all.prefix(Self.maximumLines)

        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                Text(line.isEmpty ? " " : String(line))
                    .font(.system(size: 11 * scale, design: .monospaced))
                    .foregroundStyle(foreground(for: line))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(background(for: line))
            }
            if all.count > Self.maximumLines {
                Text("… \(all.count - Self.maximumLines) more lines")
                    .font(.system(size: 10 * scale))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
            }
        }
        .textSelection(.enabled)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
    }

    private func foreground(for line: Substring) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return .secondary }
        if line.hasPrefix("@@") { return .purple }
        if line.hasPrefix("+") { return .green }
        if line.hasPrefix("-") { return .red }
        return .primary
    }

    private func background(for line: Substring) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return .clear }
        if line.hasPrefix("+") { return Color.green.opacity(0.10) }
        if line.hasPrefix("-") { return Color.red.opacity(0.10) }
        return .clear
    }
}
