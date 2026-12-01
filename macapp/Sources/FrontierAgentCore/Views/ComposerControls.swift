import SwiftUI

/// Model and mode pickers, sitting at the composer's bottom-right.
///
/// Both are spawn-time arguments to the runtime, so changing either restarts the
/// child process. The menus say so rather than letting a restart look like a
/// glitch: switching model keeps the conversation (via `--resume`), switching mode
/// starts a new one.
struct ComposerControls: View {
    @Bindable var model: AppModel
    /// Opens the settings window. Owned by the app so this view stays presentational.
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            // Bottom-left, apart from the two spawn-time pickers on the right:
            // this one takes effect mid-run, and grouping it with controls that
            // restart the child would imply it does too.
            permissionMenu
            Spacer()
            modelMenu
                .disabled(model.run.phase.isActive)
            modeMenu
                .disabled(model.run.phase.isActive)
        }
        .font(.system(size: 11))
    }

    // MARK: - Model

    /// Grouped by provider, because a bare model id like `qwen-max` says nothing
    /// about which endpoint serves it once two providers offer overlapping names.
    private var modelMenu: some View {
        Menu {
            ForEach(model.providers) { provider in
                if provider.isRepositoryDefault {
                    modelItem(
                        id: ModelProfile.repositoryDefault.modelID,
                        label: "Repository default (.env)"
                    )
                } else if !provider.models.isEmpty {
                    Section(provider.name) {
                        ForEach(provider.models) { entry in
                            modelItem(id: entry.id, label: entry.displayName)
                        }
                    }
                }
            }
            Divider()
            Button("Configure Models…", action: openSettings)
        } label: {
            chip(icon: "cpu", text: currentLabel, warning: false)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(helpText)
    }

    /// A `Toggle` rather than a `Button` with a checkmark `Label`: macOS drops a
    /// menu item's icon and renders text only, so the selected row was
    /// indistinguishable from the rest. Toggle draws the system checkmark and
    /// carries the selected state to accessibility.
    private func modelItem(id: UUID, label: String) -> some View {
        Toggle(label, isOn: .init(
            get: { id == model.selectedModelID },
            set: { if $0 { model.selectModel(id) } }
        ))
    }

    private var currentLabel: String {
        guard let (_, entry) = model.resolvedSelection() else { return "Default" }
        return entry.displayName
    }

    private var helpText: String {
        guard let (provider, entry) = model.resolvedSelection() else {
            return "Using the model configured in the checkout's .env"
        }
        let base = "\(entry.modelID) · \(provider.wireProtocol.shortName)"
        return model.hello == nil
            ? base
            : "\(base) · switching keeps this conversation"
    }

    // MARK: - Mode

    private var modeMenu: some View {
        Menu {
            ForEach(AppModel.availableModes, id: \.self) { name in
                // Same reason as modelItem: a checkmark Label renders as bare text.
                Toggle(Self.modeLabel(name), isOn: .init(
                    get: { name == model.mode },
                    set: { if $0 { model.selectMode(name) } }
                ))
            }
        } label: {
            chip(icon: "square.stack.3d.up", text: Self.modeLabel(model.mode), warning: false)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(model.hello == nil
              ? "Workflow mode"
              : "Workflow mode · switching starts a new session")
    }

    static func modeLabel(_ name: String) -> String {
        switch name {
        case "react": return "ReAct"
        case "agent_team": return "Agent Team"
        case "coding": return "Coding"
        case "research": return "Research"
        default: return name
        }
    }

    // MARK: - Permissions

    /// Unlike the other two, this applies to the running child immediately.
    ///
    /// Each row carries its consequence as a second line, because the labels alone
    /// do not distinguish `auto` from `bypass` — both read as "don't ask me".
    private var permissionMenu: some View {
        Menu {
            ForEach(PermissionMode.allCases) { candidate in
                // Same reason as modelItem: a checkmark Label renders as bare text.
                Toggle(isOn: .init(
                    get: { candidate == model.permissionMode },
                    set: { if $0 { model.selectPermissionMode(candidate) } }
                )) {
                    Text(candidate.displayName)
                    Text(candidate.explanation)
                }
            }
        } label: {
            chip(
                icon: model.permissionMode.symbolName,
                text: model.permissionMode.displayName,
                warning: model.permissionMode.isElevated
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(permissionHelp)
    }

    private var permissionHelp: String {
        let base = "\(model.permissionMode.explanation)。切换立即生效"
        return model.permissionMode == .bypass
            ? "\(base)。高危命令仍会被拒绝"
            : base
    }

    // MARK: - Shared

    private func chip(icon: String, text: String, warning: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : icon)
                .font(.system(size: 9))
            Text(text)
                .lineLimit(1)
        }
        .foregroundStyle(warning ? .orange : .secondary)
    }
}
