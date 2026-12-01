import Foundation

/// Protocol version this client understands. Sent by the runtime on every line.
public let supportedProtocolVersion = 1

/// One event from the Python runtime.
///
/// The envelope is always present; `payload` carries the type-specific fields.
/// Unknown event types decode to `.unknown` rather than failing: the runtime is
/// versioned separately from the app, and a newer runtime emitting an event this
/// build has never heard of must not break the stream.
public struct AgentEvent: Sendable {
    public let version: Int
    public let sequence: Int
    public let timestamp: Date
    public let payload: Payload

    public init(version: Int, sequence: Int, timestamp: Date, payload: Payload) {
        self.version = version
        self.sequence = sequence
        self.timestamp = timestamp
        self.payload = payload
    }
}

extension AgentEvent {
    public enum Channel: String, Sendable {
        case thinking
        case content
    }

    public enum Payload: Sendable {
        /// Session identity and the paths the UI needs, including the outputs
        /// directory that "Reveal in Finder" opens.
        case hello(Hello)
        case banner(model: String, cwd: String, autoApprove: Bool, mode: String)
        case resumed(sessionID: String, messages: Int)

        /// A streamed fragment, tagged with the attempt that produced it.
        case delta(Delta)
        /// Attempt lifecycle. `discard` means every buffered delta for this
        /// attempt must be dropped — the runtime threw the attempt away.
        case attempt(Attempt)
        case turnEnd
        case turnText(aiText: String, thinking: String)
        case turn(turn: Int, maxTurns: Int, toolCalls: Int)
        case loopStart(maxTurns: Int)
        case loopEnd(stoppedBy: String, turns: Int)
        case loopCancelled

        case toolCall(ToolCall)
        case toolResult(ToolResult)
        case activity(Activity)
        case diff(text: String, added: Int, removed: Int)

        case approvalRequest(ApprovalRequest)
        case approvalCancelled(id: String)

        case todos([TodoItem])
        case changes([ChangeRow])
        case planReview(plan: String)

        case usage(total: Int?, contextPercentLeft: Int?, window: Int?)
        case working(active: Bool)

        case taskBegin(text: String)
        case taskEnd(stopped: Bool, cancelled: Bool)
        case stopping
        case final(Completion)
        case incomplete(Completion)

        case note(String)
        case error(String)
        case llmFailure(message: String, configurationError: Bool)
        case queued(text: String)
        case echoUser(text: String)
        case attachments([Attachment])
        case pong(echo: String)
        case exit(code: Int)
        case rule

        /// An event type this build does not know. Retained so the UI can log it
        /// without discarding the stream.
        case unknown(type: String)
    }

    public struct Hello: Sendable {
        public let pid: Int
        public let sessionID: String
        public let cwd: String
        public let mode: String
        public let model: String
        public let runDirectory: String
        public let outputsDirectory: String
        public let hostOutputsDirectory: String
        public let tracePath: String
        public let sandbox: String
        public let autoApprove: Bool
        /// What the child actually started with, which is the authority — a stale
        /// stored preference or a rejected switch would otherwise show a mode the
        /// runtime is not in.
        public let permissionMode: PermissionMode

        /// The directory to reveal in Finder.
        ///
        /// Prefers the host path, which differs from the agent-visible path in a
        /// container run. Falls back to the agent path for native runs, where
        /// the two are the same and the host variable is empty.
        public var revealableOutputsPath: String {
            hostOutputsDirectory.isEmpty ? outputsDirectory : hostOutputsDirectory
        }
    }

    public struct Delta: Sendable {
        public let channel: Channel
        public let text: String
        public let turn: Int
        public let attemptID: String
        public let attemptIndex: Int
    }

    public struct Attempt: Sendable {
        public let turn: Int
        public let attemptID: String
        public let attemptIndex: Int
        public let phase: String
        public let outcome: String
        public let discard: Bool
        public let reason: String
        public let recoveryAction: String
        public let durationMilliseconds: Int
        public let timeToFirstTokenMilliseconds: Int?
        public let finishReason: String
    }

    public struct ToolCall: Sendable {
        public let name: String
        public let arguments: [String: JSONValue]
        public let riskReason: String
        public let dangerous: Bool
        public let callID: String
    }

    public struct ToolResult: Sendable {
        public let name: String
        public let result: String
        public let isError: Bool
        public let milliseconds: Int
        public let callID: String
    }

    public struct Activity: Sendable {
        public let kind: String
        public let name: String
        public let callID: String
        public let isError: Bool
        public let milliseconds: Int
        public let outcome: String
    }

    public struct ApprovalRequest: Sendable, Identifiable, Equatable {
        public let id: String
        public let name: String
        public let target: String
        public let reason: String
        /// Non-empty means destructive. The UI must require a second, deliberate
        /// confirmation — the terminal gate demands the typed word "yes" here,
        /// and a GUI where one click suffices would be strictly weaker.
        public let dangerous: String
        public let preview: String
        public let previewKind: String

        public var requiresExplicitConfirmation: Bool { !dangerous.isEmpty }
    }

    public struct TodoItem: Sendable, Identifiable, Hashable {
        public let id: String
        public let content: String
        public let status: String
        public let glyph: String
        public let owner: String

        public var isDone: Bool {
            status == "completed" || status == "resolved" || status == "cancelled"
        }
    }

    public struct ChangeRow: Sendable, Identifiable, Hashable {
        public let path: String
        public let added: Int
        public let removed: Int

        public var id: String { path }
    }

    public struct Attachment: Sendable, Identifiable, Hashable {
        public let relativePath: String
        public let agentPath: String
        public let size: Int

        public var id: String { agentPath.isEmpty ? relativePath : agentPath }
    }

    public struct Completion: Sendable {
        public let text: String
        public let turns: Int
        public let toolCalls: Int
        public let stoppedBy: String

        /// True when the run was ended by a cooperative stop rather than by
        /// finishing. The engine reports this as `paused`, and it means the
        /// checkpoint was written — the session can be resumed.
        public var wasStopped: Bool { stoppedBy == "paused" }
    }
}
