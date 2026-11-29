import SwiftUI

/// Centre column: transcript, status bar, composer.
struct ConversationColumn: View {
    @Bindable var model: AppModel
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            TranscriptView(model: model)
            Divider()
            StatusBar(model: model)
            Divider()
            Composer(model: model, openSettings: openSettings)
        }
        .frame(minWidth: 420)
    }
}

/// The scrolling transcript.
struct TranscriptView: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(model.transcript.entries) { entry in
                        TranscriptRow(entry: entry, scale: model.textScale)
                            .id(entry.id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                // Bound the reading width: full-window line lengths on a wide
                // display are measurably harder to read.
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .onChange(of: model.transcript.entries.last?.id) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(id, anchor: .bottom)
                }
            }
        }
        .background(.background)
    }
}

/// One transcript entry.
struct TranscriptRow: View {
    let entry: Transcript.Entry
    let scale: Double

    var body: some View {
        switch entry.kind {
        case .user:
            bubble(entry.text, background: Color.accentColor.opacity(0.12))

        case .thinking:
            Text(entry.text)
                .font(.system(size: 12 * scale, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

        case .assistant:
            Text(entry.text)
                .font(.system(size: 13 * scale))
                .textSelection(.enabled)

        case .toolCall(let name, _, let dangerous):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: dangerous
                      ? "exclamationmark.triangle.fill" : "terminal")
                    .foregroundStyle(dangerous ? .orange : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 12 * scale, weight: .medium))
                    if !entry.text.isEmpty {
                        Text(entry.text)
                            .font(.system(size: 11 * scale, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }

        case .toolResult(_, _, let isError, let milliseconds):
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: isError ? "xmark.circle" : "checkmark.circle")
                        .foregroundStyle(isError ? .red : .green)
                    if milliseconds > 0 {
                        Text("\(milliseconds) ms")
                            .font(.system(size: 10 * scale))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(entry.text)
                    .font(.system(size: 11 * scale, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

        case .diff(let added, let removed):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("+\(added)").foregroundStyle(.green)
                    Text("−\(removed)").foregroundStyle(.red)
                }
                .font(.system(size: 11 * scale, weight: .medium))
                DiffView(text: entry.text, scale: scale)
            }

        case .note:
            Label(entry.text, systemImage: "info.circle")
                .font(.system(size: 11 * scale))
                .foregroundStyle(.secondary)

        case .error:
            Label(entry.text, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12 * scale))
                .foregroundStyle(.red)
                .textSelection(.enabled)

        case .elision(let dropped):
            Text("\(dropped) earlier entries hidden")
                .font(.system(size: 10 * scale))
                .foregroundStyle(.tertiary)

        case .final(let stoppedBy):
            VStack(alignment: .leading, spacing: 6) {
                if stoppedBy == "paused" {
                    Label("Stopped — this session can be resumed",
                          systemImage: "pause.circle")
                        .font(.system(size: 11 * scale))
                        .foregroundStyle(.orange)
                }
                Text(entry.text)
                    .font(.system(size: 13 * scale))
                    .textSelection(.enabled)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func bubble(_ text: String, background: Color) -> some View {
        Text(text)
            .font(.system(size: 13 * scale))
            .textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: 8))
    }
}
