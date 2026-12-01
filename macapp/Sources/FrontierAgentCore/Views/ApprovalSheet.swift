import SwiftUI

/// The approval gate.
///
/// A GUI makes approving easier than a terminal does — one click versus reading a
/// command and typing a key — so this sheet deliberately keeps the friction the
/// terminal has:
///
/// * The exact target (command, path) is shown verbatim, never elided.
/// * A `dangerous` call requires typing "yes", matching the line-mode gate that
///   refuses to accept a single keypress for a destructive operation.
/// * Dismissing without answering is a rejection, not an approval.
/// * "Allow all" is present but not the default button, and it says what it does.
struct ApprovalSheet: View {
    let request: AgentEvent.ApprovalRequest
    @Bindable var model: AppModel

    @State private var confirmation = ""
    @State private var redirect = ""
    @State private var showRedirect = false
    @FocusState private var confirmationFocused: Bool

    private var canApprove: Bool {
        guard request.requiresExplicitConfirmation else { return true }
        return confirmation.lowercased() == "yes"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if !request.target.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(request.name == "bash" ? "Command" : "Target")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        Text(request.target)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 90)
                    .padding(8)
                    .background(.quaternary.opacity(0.5),
                                in: RoundedRectangle(cornerRadius: 6))
                }
            }

            if !request.preview.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Preview")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        DiffView(text: request.preview, scale: 1.0)
                    }
                    .frame(maxHeight: 180)
                }
            }

            if request.requiresExplicitConfirmation {
                dangerConfirmation
            }

            if showRedirect {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tell the agent what to do instead")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("Try a different approach…", text: $redirect, axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                }
            }

            actions
        }
        .padding(20)
        .frame(width: 520)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: request.requiresExplicitConfirmation
                  ? "exclamationmark.triangle.fill" : "hand.raised.fill")
                .font(.system(size: 22))
                .foregroundStyle(request.requiresExplicitConfirmation ? .red : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Approve \(request.name)?")
                    .font(.headline)
                Text(request.requiresExplicitConfirmation
                     ? request.dangerous
                     : request.reason)
                    .font(.callout)
                    .foregroundStyle(request.requiresExplicitConfirmation ? .red : .secondary)
            }
        }
    }

    private var dangerConfirmation: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This is destructive. Type \"yes\" to confirm.")
                .font(.caption.weight(.medium))
                .foregroundStyle(.red)
            TextField("yes", text: $confirmation)
                .textFieldStyle(.roundedBorder)
                .focused($confirmationFocused)
                .onAppear { confirmationFocused = true }
        }
    }

    private var actions: some View {
        HStack {
            Button("Stop Task") { model.requestStop() }

            Button("Reject") {
                model.respondToApproval(approved: false)
            }
            .keyboardShortcut(.cancelAction)

            Button(showRedirect ? "Send Instruction" : "Redirect…") {
                if showRedirect {
                    model.respondToApproval(approved: false, feedback: redirect)
                } else {
                    showRedirect = true
                }
            }
            .disabled(showRedirect && redirect.trimmingCharacters(in: .whitespaces).isEmpty)

            Spacer()

            Button("Always Allow This") {
                model.respondToApproval(approved: true, remember: true)
            }
            .disabled(!canApprove)
            .help("Approve and save a rule so this exact command is not asked again")

            Button("Approve") {
                model.respondToApproval(approved: true)
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!canApprove)
        }
    }
}
