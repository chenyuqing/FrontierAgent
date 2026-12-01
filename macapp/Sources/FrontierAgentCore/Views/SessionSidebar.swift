import AppKit
import SwiftUI

/// Left sidebar: the working folder and its resumable sessions.
///
/// Sessions are read from disk each time rather than cached, because the runtime
/// rewrites `session.json` after every turn and its write is best-effort — the
/// file's presence on disk is the only trustworthy answer to "can this resume".
struct SessionSidebar: View {
    @Bindable var model: AppModel
    @State private var sessions: [ResumableSession] = []
    @State private var query = ""
    @State private var renaming: ResumableSession?
    @State private var renameText = ""
    @State private var deleting: ResumableSession?

    private var filtered: [ResumableSession] {
        guard !query.isEmpty else { return sessions }
        let needle = query.lowercased()
        return sessions.filter {
            $0.displayName.lowercased().contains(needle)
                || $0.mode.lowercased().contains(needle)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            List {
                workspaceSection
                sessionSection
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "Filter sessions")
        }
        .task { reload() }
        .onChange(of: model.run.phase) { _, phase in
            // A finished run means a new checkpoint exists.
            if case .finished = phase { reload() }
        }
        .onChange(of: model.workingDirectory) { _, _ in reload() }
        .sheet(item: $renaming) { session in
            renameSheet(session)
        }
        .confirmationDialog(
            "Delete this session?",
            isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { session in
            Button("Delete Permanently", role: .destructive) {
                performDelete(session)
            }
        } message: { session in
            Text(deleteWarning(session))
        }
    }

    // MARK: - Sections

    private var workspaceSection: some View {
        Section("Workspace") {
            if let directory = model.workingDirectory {
                Label(directory.lastPathComponent, systemImage: "folder")
                    .help(directory.path)
            } else {
                Text("No folder chosen")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
            Button("Choose Folder…", action: chooseWorkingDirectory)
                .buttonStyle(.link)
                .disabled(model.run.phase.isActive)

            Button("New Session") {
                model.startFreshSession()
                reload()
            }
            .buttonStyle(.link)
            .disabled(model.workingDirectory == nil || model.run.phase.isActive)
        }
    }

    private var sessionSection: some View {
        Section("Sessions") {
            if filtered.isEmpty {
                Text(sessions.isEmpty ? "No saved sessions" : "No matches")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            } else {
                ForEach(filtered) { session in
                    sessionRow(session)
                }
            }
        }
    }

    private func sessionRow(_ session: ResumableSession) -> some View {
        let isCurrent = session.id == model.hello?.sessionID

        return Button {
            model.startSession(resuming: session.id)
        } label: {
            HStack(spacing: 6) {
                if isCurrent {
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(ComposerControls.modeLabel(session.mode)) · "
                         + "\(session.messageCount) messages · "
                         + session.modifiedAt.formatted(.relative(presentation: .numeric)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
        .disabled(model.run.phase.isActive)
        .help(isCurrent ? "This is the current session" : "Resume this session")
        .contextMenu {
            Button("Resume") { model.startSession(resuming: session.id) }

            Button("Rename…") {
                renameText = session.name
                renaming = session
            }

            Button("Show Outputs in Finder") {
                guard let outputs = session.outputsDirectory else { return }
                NSWorkspace.shared.activateFileViewerSelecting([outputs])
            }
            .disabled(session.outputsDirectory == nil)

            Button("Show Run Folder in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([session.runDirectory])
            }

            Divider()

            Button("Delete…", role: .destructive) { deleting = session }
                .disabled(isCurrent)
        }
    }

    // MARK: - Rename

    private func renameSheet(_ session: ResumableSession) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename session")
                .font(.headline)
            Text(session.id)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)

            TextField("Name", text: $renameText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 320)

            HStack {
                Spacer()
                Button("Cancel") { renaming = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Rename") { performRename(session) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    private func performRename(_ session: ResumableSession) {
        do {
            try session.rename(to: renameText.trimmingCharacters(in: .whitespaces))
            renaming = nil
            reload()
        } catch {
            model.reportSidebarError("Could not rename: \(error)")
            renaming = nil
        }
    }

    // MARK: - Delete

    /// Spells out exactly what is destroyed, including deliverables.
    private func deleteWarning(_ session: ResumableSession) -> String {
        let size = ByteCountFormatter.string(
            fromByteCount: session.diskSize, countStyle: .file
        )
        let outputs = session.outputsDirectory == nil
            ? "It has no deliverables."
            : "This includes its deliverables in outputs/."
        return """
            \(session.displayName) — \(size) in \
            \(session.runDirectory.lastPathComponent).
            \(outputs) This cannot be undone.
            """
    }

    private func performDelete(_ session: ResumableSession) {
        do {
            try session.delete()
            deleting = nil
            reload()
        } catch {
            model.reportSidebarError("Could not delete: \(error)")
            deleting = nil
        }
    }

    // MARK: - Helpers

    private func reload() {
        sessions = model.resumableSessions()
    }

    private func chooseWorkingDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Work Here"
        panel.message = "Select the folder the agent should work in."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.setWorkingDirectory(url)
        reload()
    }
}
