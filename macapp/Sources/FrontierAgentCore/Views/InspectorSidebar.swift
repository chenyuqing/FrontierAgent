import SwiftUI

/// Right sidebar: task board, changed files, session facts.
struct InspectorSidebar: View {
    @Bindable var model: AppModel
    @State private var tab = Tab.tasks

    enum Tab: String, CaseIterable, Identifiable {
        case tasks = "Tasks"
        case changes = "Changes"
        case session = "Session"

        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)

            Divider()

            ScrollView {
                switch tab {
                case .tasks: taskBoard
                case .changes: changeList
                case .session: sessionFacts
                }
            }
        }
        .background(.regularMaterial)
    }

    private var taskBoard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.todos.isEmpty {
                empty("No tasks yet")
            } else {
                let done = model.todos.filter(\.isDone).count
                Text("\(done)/\(model.todos.count) complete")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(model.todos) { todo in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: icon(for: todo))
                            .foregroundStyle(color(for: todo))
                            .font(.system(size: 11))
                        Text(todo.content)
                            .font(.system(size: 11))
                            .strikethrough(todo.isDone)
                            .foregroundStyle(todo.isDone ? .secondary : .primary)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var changeList: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.changes.isEmpty {
                empty("No files changed")
            } else {
                ForEach(model.changes) { row in
                    HStack(spacing: 6) {
                        Text(URL(fileURLWithPath: row.path).lastPathComponent)
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .help(row.path)
                        Spacer()
                        Text("+\(row.added)").foregroundStyle(.green)
                        Text("−\(row.removed)").foregroundStyle(.red)
                    }
                    .font(.system(size: 10, design: .monospaced))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sessionFacts: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let hello = model.hello {
                fact("Model", hello.model)
                fact("Mode", hello.mode)
                // Named explicitly: --native is not an OS sandbox, and a GUI
                // makes approving easier than a terminal does. The user should be
                // able to see which boundary they actually have.
                fact("Sandbox", hello.sandbox.isEmpty ? "none" : hello.sandbox)
                if hello.autoApprove {
                    Label("Auto-approve is on", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                }
                fact("Session", hello.sessionID)
                if let tokens = model.run.totalTokens {
                    fact("Tokens", tokens.formatted())
                }
                if let ttft = model.run.timeToFirstToken {
                    fact("First token", "\(ttft) ms")
                }
            } else {
                empty("No session running")
            }

            if !model.diagnostics.isEmpty {
                Divider()
                Text("Runtime log")
                    .font(.caption.weight(.medium))
                ForEach(Array(model.diagnostics.suffix(20).enumerated()), id: \.offset) {
                    _, line in
                    Text(line)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(2)
        }
    }

    private func empty(_ message: String) -> some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 24)
    }

    private func icon(for todo: AgentEvent.TodoItem) -> String {
        switch todo.status {
        case "completed", "resolved": return "checkmark.circle.fill"
        case "in_progress", "active": return "circle.lefthalf.filled"
        case "blocked": return "exclamationmark.circle"
        case "cancelled": return "xmark.circle"
        default: return "circle"
        }
    }

    private func color(for todo: AgentEvent.TodoItem) -> Color {
        switch todo.status {
        case "completed", "resolved": return .green
        case "in_progress", "active": return .accentColor
        case "blocked": return .orange
        case "cancelled": return .secondary
        default: return .secondary
        }
    }
}
