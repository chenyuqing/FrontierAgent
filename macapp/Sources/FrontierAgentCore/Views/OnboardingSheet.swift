import SwiftUI

/// First-run setup: the runtime, then the project folder.
///
/// Two separate choices, deliberately. The app does not embed Python, so it needs
/// a FrontierAgent checkout to run. It also needs a folder to *work in*, and that
/// must not be the checkout: the agent writes `<cwd>/.apodex/runs/…` and its
/// deliverables there, so pointing it at its own source tree makes it operate on
/// the tool instead of on the user's work.
struct OnboardingSheet: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            step(
                number: 1,
                title: "FrontierAgent checkout",
                detail: "The folder containing .venv and the apodex package.",
                value: model.location?.repositoryRoot.path,
                isDone: model.location != nil,
                action: chooseCheckout
            )

            step(
                number: 2,
                title: "Project folder",
                detail: "Where the agent works. Runs and deliverables land here.",
                value: model.workingDirectory?.path,
                isDone: model.workingDirectory != nil,
                action: chooseWorkingDirectory
            )
            .disabled(model.location == nil)
            .opacity(model.location == nil ? 0.45 : 1)

            if let error = model.locationError {
                errorBox(error)
            }

            HStack {
                Spacer()
                Button("Start") {}
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.needsOnboarding)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "chevron.up.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Set up FrontierAgent")
                    .font(.headline)
                Text("Two folders, once.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func step(
        number: Int,
        title: String,
        detail: String,
        value: String?,
        isDone: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "\(number).circle")
                .font(.system(size: 18))
                .foregroundStyle(isDone ? .green : .secondary)

            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let value {
                    Text(value)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(value)
                }
            }

            Spacer()
            Button(isDone ? "Change…" : "Choose…", action: action)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
    }

    private func errorBox(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("That folder will not work", systemImage: "xmark.octagon.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(.red)
            Text(message)
                .font(.system(size: 11))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private func chooseCheckout() {
        guard let url = pickDirectory(
            prompt: "Use This Checkout",
            message: "Select the FrontierAgent repository root."
        ) else { return }
        model.adoptRepositoryRoot(url)
    }

    private func chooseWorkingDirectory() {
        guard let url = pickDirectory(
            prompt: "Work Here",
            message: "Select the folder the agent should work in."
        ) else { return }
        model.setWorkingDirectory(url)
    }

    private func pickDirectory(prompt: String, message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = message
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}
