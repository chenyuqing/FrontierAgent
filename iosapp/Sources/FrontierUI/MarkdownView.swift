import SwiftUI
import FrontierRichText

struct MarkdownView: View {
    let text: String
    var body: some View { RichMarkdownView(text) }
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
