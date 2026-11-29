import SwiftUI
import UniformTypeIdentifiers

/// The input area, with drag-and-drop for attachments.
struct Composer: View {
    @Bindable var model: AppModel
    let openSettings: () -> Void
    @FocusState private var focused: Bool
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.attachments.isEmpty {
                attachmentRow
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: $model.composerText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13 * model.textScale))
                    .lineLimit(1...8)
                    .focused($focused)
                    // A vertical-axis TextField treats Return as a newline and
                    // never fires .onSubmit, so Return has to be intercepted
                    // here. Shift+Return keeps the newline, which is what a
                    // multi-line prompt needs.
                    .onKeyPress(phases: .down) { press in
                        guard press.key == .return else { return .ignored }
                        guard !press.modifiers.contains(.shift) else { return .ignored }
                        model.submitComposer()
                        return .handled
                    }

                Button(action: model.submitComposer) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 20))
                }
                .buttonStyle(.plain)
                .disabled(model.composerText.trimmingCharacters(in: .whitespaces).isEmpty)
                .help(model.run.phase.isActive
                      ? "Queue this for the next turn"
                      : "Send")
            }
            .padding(10)
            .background(.quaternary.opacity(isTargeted ? 0.7 : 0.35),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }

            ComposerControls(model: model, openSettings: openSettings)
        }
        .padding(12)
        .background(.bar)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted, perform: handleDrop)
        .onAppear { focused = true }
    }

    private var placeholder: String {
        model.run.phase.isActive
            ? "Add an instruction — it lands at the next turn"
            : "Ask for something · Return to send, Shift+Return for a new line"
    }

    private var attachmentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.attachments) { attachment in
                    Label(
                        attachment.relativePath.isEmpty
                            ? attachment.agentPath : attachment.relativePath,
                        systemImage: "paperclip"
                    )
                    .font(.system(size: 10))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
                }
            }
        }
    }

    /// Resolves dropped file URLs and hands them to the runtime.
    ///
    /// The provider is asked for a URL rather than file contents: the runtime
    /// copies attachments into its own read-only staging directory, deliberately
    /// outside the writable workspace, so it needs paths.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        // The completion handlers run concurrently on arbitrary queues, so the
        // results are collected behind a lock rather than into a captured var.
        let collector = DroppedURLCollector()
        let group = DispatchGroup()

        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { collector.add(url) }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            let urls = collector.drain()
            guard !urls.isEmpty else { return }
            MainActor.assumeIsolated { model.attach(urls: urls) }
        }
        return true
    }
}

/// Accumulates dropped URLs from concurrent provider callbacks.
private final class DroppedURLCollector: @unchecked Sendable {
    private var urls: [URL] = []
    private let lock = NSLock()

    func add(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        urls.append(url)
    }

    func drain() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        let result = urls
        urls.removeAll()
        return result
    }
}
