import Combine
import SwiftUI

/// Bottom bar: elapsed time, turn progress, phase, Stop, Reveal in Finder.
///
/// The progress figure is deliberately "turn N of M" and not a percentage. The
/// runtime exposes no completion estimate — a run can end at turn 3 of 50 — so a
/// percentage would be invented.
struct StatusBar: View {
    @Bindable var model: AppModel
    /// One shared tick drives elapsed time for every observer.
    @State private var timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 12) {
            phaseIndicator

            if model.run.phase.isActive || model.run.elapsed > 0 {
                Label(model.run.elapsedLabel, systemImage: "clock")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if let progress = model.run.turnProgress {
                HStack(spacing: 6) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .frame(width: 80)
                    Text("turn \(model.run.turn)/\(model.run.maxTurns)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if let percent = model.run.contextPercentLeft {
                Text("context \(percent)%")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(percent < 20 ? .orange : .secondary)
                    .help("Share of the context window still available")
            }

            Spacer()

            if model.run.phase.isActive {
                Button(role: .destructive, action: model.requestStop) {
                    Label("Stop", systemImage: "stop.fill")
                }
                .help("Land at the next turn boundary, keeping partial work")
                .disabled(model.run.phase == .stopping)
            }

            Button(action: model.revealOutputsInFinder) {
                Label("Show in Finder", systemImage: "folder")
            }
            .disabled(!model.canRevealOutputs)
            .help(model.canRevealOutputs
                  ? "Open the outputs folder for this run"
                  : "No outputs have been written yet")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .onReceive(timer) { _ in model.run.tick() }
    }

    private var phaseIndicator: some View {
        HStack(spacing: 6) {
            if model.run.phase.isActive {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
            }
            Text(model.run.phase.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(phaseColor)
        }
    }

    private var phaseColor: Color {
        switch model.run.phase {
        case .failed: return .red
        case .awaitingApproval: return .orange
        case .stopping: return .orange
        case .idle: return .secondary
        default: return .primary
        }
    }
}
