import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct MessageCopyButton: View {
    let text: String
    let role: String
    let id: UUID
    @State private var copied = false
    @State private var copyCount = 0
    var body: some View {
        Button {
            #if os(iOS)
            UIPasteboard.general.string = text
            #else
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #endif
            copied = true
            copyCount += 1
        } label: {
            Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                .frame(minWidth: 60, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
        .accessibilityLabel(copied ? "已复制" : role == "user" ? "复制发送内容" : "复制回复内容")
        .accessibilityIdentifier("copy-message-" + role + "-" + id.uuidString)
        .task(id: copyCount) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }
}
