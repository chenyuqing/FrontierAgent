import AppKit
import SwiftUI

/// Instructions for registering a provider the app does not already list.
///
/// This shows a block to paste rather than writing `config/providers.yaml`
/// directly. That file is tracked by git, and a GUI silently editing a tracked
/// config would produce diffs the user did not author — worse, it would be doing
/// it in the checkout that also holds the tool's own source.
struct ProviderYAMLHelp: View {
    let repositoryRoot: URL?
    @Environment(\.dismiss) private var dismiss

    @State private var providerName = "moonshot"
    @State private var isAnthropicWire = false

    private var envPrefix: String {
        providerName
            .uppercased()
            .map { $0.isLetter || $0.isNumber ? String($0) : "_" }
            .joined()
    }

    private var yaml: String {
        """
        # in config/providers.yaml, under `providers:`
          \(providerName):
            type: \(isAnthropicWire ? "anthropic" : "openai_compat")
            api_key: ${\(envPrefix)_API_KEY}
            base_url: ${\(envPrefix)_BASE_URL}
        """
    }

    private var envBlock: String {
        """
        # in .env  (gitignored — this is where the secret belongs)
        \(envPrefix)_API_KEY=sk-...
        \(envPrefix)_BASE_URL=https://api.example.com/v1
        """
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Add a provider")
                    .font(.headline)
                Text("""
                    Two edits in the checkout. The registry entry is committed and \
                    holds only variable references; the values go in .env.
                    """)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Name")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("", text: $providerName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 160)
                }
                Toggle("Anthropic wire format", isOn: $isAnthropicWire)
                    .font(.callout)
                    .padding(.top, 14)
                Spacer()
            }

            snippet(title: "1 · config/providers.yaml", body: yaml)
            snippet(title: "2 · .env", body: envBlock)

            Text("Then reopen this window — the new provider appears in the list.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                if let repositoryRoot {
                    Button("Reveal Checkout") {
                        NSWorkspace.shared.activateFileViewerSelecting([
                            repositoryRoot.appendingPathComponent("config/providers.yaml")
                        ])
                    }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func snippet(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(body, forType: .string)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            Text(body)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}
