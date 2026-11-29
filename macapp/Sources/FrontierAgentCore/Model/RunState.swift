import Foundation

/// Progress and timing for one run.
///
/// There is no true percentage available. The runtime reports the current turn
/// against `max_turns`, and a run can finish at turn 3 of 50 or stop at 50 — so
/// a percentage bar would be fiction. What it does expose honestly: elapsed
/// time, turn N of max, the current phase, and how much context is left.
@Observable
public final class RunState {
    /// What the agent is doing, for the status line.
    public enum Phase: Equatable, Sendable {
        case idle
        case thinking
        case responding
        case runningTool(name: String)
        case awaitingApproval(name: String)
        case stopping
        case finished(stoppedBy: String)
        case failed(String)

        public var label: String {
            switch self {
            case .idle: return "Idle"
            case .thinking: return "Thinking"
            case .responding: return "Responding"
            case .runningTool(let name): return "Running \(name)"
            case .awaitingApproval(let name): return "Waiting for you — \(name)"
            case .stopping: return "Stopping at the next turn"
            case .finished(let stoppedBy):
                return stoppedBy == "paused" ? "Stopped" : "Done"
            case .failed: return "Failed"
            }
        }

        public var isActive: Bool {
            switch self {
            case .idle, .finished, .failed: return false
            case .thinking, .responding, .runningTool, .awaitingApproval, .stopping: return true
            }
        }
    }

    public private(set) var phase: Phase = .idle
    public private(set) var turn = 0
    public private(set) var maxTurns = 0
    public private(set) var toolCalls = 0
    public private(set) var elapsed: TimeInterval = 0
    public private(set) var totalTokens: Int?
    public private(set) var contextPercentLeft: Int?
    /// Time to first token of the most recent attempt, in milliseconds.
    public private(set) var timeToFirstToken: Int?

    private var startedAt: Date?

    public init() {}

    /// Fractional turn progress, or nil when `max_turns` is unknown.
    ///
    /// Presented as "turn N of M" rather than a percentage of the work: turns are
    /// a budget ceiling, not a measure of how much remains.
    public var turnProgress: Double? {
        guard maxTurns > 0 else { return nil }
        return min(1.0, Double(turn) / Double(maxTurns))
    }

    public var elapsedLabel: String {
        let total = Int(elapsed)
        let minutes = total / 60
        let seconds = total % 60
        if minutes >= 60 {
            return String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    // MARK: - Transitions

    public func begin() {
        startedAt = Date()
        elapsed = 0
        turn = 0
        toolCalls = 0
        totalTokens = nil
        contextPercentLeft = nil
        timeToFirstToken = nil
        phase = .thinking
    }

    /// Recomputes elapsed time. Driven by the UI's timer rather than an internal
    /// one so a single tick updates every observer at once.
    public func tick() {
        guard let startedAt, phase.isActive else { return }
        elapsed = Date().timeIntervalSince(startedAt)
    }

    public func setPhase(_ phase: Phase) {
        self.phase = phase
    }

    public func noteTurn(turn: Int, maxTurns: Int, toolCalls: Int) {
        self.turn = turn
        if maxTurns > 0 { self.maxTurns = maxTurns }
        self.toolCalls += toolCalls
    }

    public func noteLoopStart(maxTurns: Int) {
        if maxTurns > 0 { self.maxTurns = maxTurns }
    }

    public func noteUsage(total: Int?, contextPercentLeft: Int?) {
        if let total { totalTokens = total }
        if let contextPercentLeft { self.contextPercentLeft = contextPercentLeft }
    }

    public func noteTimeToFirstToken(_ milliseconds: Int?) {
        if let milliseconds { timeToFirstToken = milliseconds }
    }

    public func finish(stoppedBy: String) {
        tick()
        phase = .finished(stoppedBy: stoppedBy)
    }

    public func fail(_ message: String) {
        tick()
        phase = .failed(message)
    }

    public func reset() {
        startedAt = nil
        elapsed = 0
        turn = 0
        maxTurns = 0
        toolCalls = 0
        totalTokens = nil
        contextPercentLeft = nil
        timeToFirstToken = nil
        phase = .idle
    }
}
