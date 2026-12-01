import Foundation

/// Turns JSONL lines from the runtime into `AgentEvent` values.
///
/// Decoding is written by hand rather than derived. The wire format is a flat
/// object discriminated by `t`, so a synthesised `Codable` conformance would
/// need a nested payload container the Python side does not produce — and a
/// hand-written decoder is also where forward compatibility lives: an unknown
/// `t` yields `.unknown` instead of throwing.
public struct EventDecoder: Sendable {
    public enum Failure: Error, CustomStringConvertible {
        case notJSON(line: String)
        case missingType(line: String)

        public var description: String {
            switch self {
            case .notJSON(let line):
                return "not JSON: \(line.prefix(120))"
            case .missingType(let line):
                return "no event type: \(line.prefix(120))"
            }
        }
    }

    public init() {}

    /// Decodes one line. Returns nil for blank lines.
    public func decode(line: String) throws -> AgentEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let data = trimmed.data(using: .utf8) else {
            throw Failure.notJSON(line: trimmed)
        }
        let raw: [String: JSONValue]
        do {
            raw = try JSONDecoder().decode([String: JSONValue].self, from: data)
        } catch {
            throw Failure.notJSON(line: trimmed)
        }
        guard let type = raw.string("t") else {
            throw Failure.missingType(line: trimmed)
        }

        let milliseconds = raw.int("ts") ?? 0
        return AgentEvent(
            version: raw.int("v") ?? supportedProtocolVersion,
            sequence: raw.int("seq") ?? 0,
            timestamp: Date(timeIntervalSince1970: Double(milliseconds) / 1000),
            payload: payload(type: type, raw: raw)
        )
    }

    private func payload(type: String, raw: [String: JSONValue]) -> AgentEvent.Payload {
        switch type {
        case "hello":
            return .hello(
                AgentEvent.Hello(
                    pid: raw.int("pid") ?? 0,
                    sessionID: raw.string("session_id") ?? "",
                    cwd: raw.string("cwd") ?? "",
                    mode: raw.string("mode") ?? "",
                    model: raw.string("model") ?? "",
                    runDirectory: raw.string("run_dir") ?? "",
                    outputsDirectory: raw.string("outputs_dir") ?? "",
                    hostOutputsDirectory: raw.string("host_outputs_dir") ?? "",
                    tracePath: raw.string("trace_path") ?? "",
                    sandbox: raw.string("sandbox") ?? "",
                    autoApprove: raw.bool("auto_approve") ?? false,
                    // An older runtime omits this; its `--yes` maps onto the two
                    // modes that existed before there was a third.
                    permissionMode: raw.string("permission_mode")
                        .flatMap(PermissionMode.init(rawValue:))
                        ?? (raw.bool("auto_approve") == true ? .auto : .ask)
                )
            )

        case "banner":
            return .banner(
                model: raw.string("model") ?? "",
                cwd: raw.string("cwd") ?? "",
                autoApprove: raw.bool("auto_approve") ?? false,
                mode: raw.string("mode") ?? ""
            )

        case "resumed":
            return .resumed(
                sessionID: raw.string("session_id") ?? "",
                messages: raw.int("messages") ?? 0
            )

        case "delta":
            let channel = AgentEvent.Channel(rawValue: raw.string("channel") ?? "") ?? .content
            return .delta(
                AgentEvent.Delta(
                    channel: channel,
                    text: raw.string("text") ?? "",
                    turn: raw.int("turn") ?? 0,
                    attemptID: raw.string("attempt_id") ?? "",
                    attemptIndex: raw.int("attempt_index") ?? 1
                )
            )

        case "attempt":
            return .attempt(
                AgentEvent.Attempt(
                    turn: raw.int("turn") ?? 0,
                    attemptID: raw.string("attempt_id") ?? "",
                    attemptIndex: raw.int("attempt_index") ?? 1,
                    phase: raw.string("phase") ?? "",
                    outcome: raw.string("outcome") ?? "",
                    discard: raw.bool("discard") ?? false,
                    reason: raw.string("reason") ?? "",
                    recoveryAction: raw.string("recovery_action") ?? "",
                    durationMilliseconds: raw.int("duration_ms") ?? 0,
                    timeToFirstTokenMilliseconds: raw.int("ttft_ms"),
                    finishReason: raw.string("finish_reason") ?? ""
                )
            )

        case "turn_end":
            return .turnEnd

        case "turn_text":
            return .turnText(
                aiText: raw.string("ai_text") ?? "",
                thinking: raw.string("thinking") ?? ""
            )

        case "turn":
            return .turn(
                turn: raw.int("turn") ?? 0,
                maxTurns: raw.int("max_turns") ?? 0,
                toolCalls: raw.int("tool_calls") ?? 0
            )

        case "loop_start":
            return .loopStart(maxTurns: raw.int("max_turns") ?? 0)

        case "loop_end":
            return .loopEnd(
                stoppedBy: raw.string("stopped_by") ?? "",
                turns: raw.int("turns") ?? 0
            )

        case "loop_cancelled":
            return .loopCancelled

        case "tool_call":
            return .toolCall(
                AgentEvent.ToolCall(
                    name: raw.string("name") ?? "",
                    arguments: raw.object("args"),
                    riskReason: raw.string("risk_reason") ?? "",
                    dangerous: raw.bool("danger") ?? false,
                    callID: raw.string("call_id") ?? ""
                )
            )

        case "tool_result":
            return .toolResult(
                AgentEvent.ToolResult(
                    name: raw.string("name") ?? "",
                    result: raw.string("result") ?? "",
                    isError: raw.bool("is_error") ?? false,
                    milliseconds: raw.int("ms") ?? 0,
                    callID: raw.string("call_id") ?? ""
                )
            )

        case "activity":
            return .activity(
                AgentEvent.Activity(
                    kind: raw.string("kind") ?? "",
                    name: raw.string("name") ?? "",
                    callID: raw.string("call_id") ?? "",
                    isError: raw.bool("is_error") ?? false,
                    milliseconds: raw.int("ms") ?? 0,
                    outcome: raw.string("outcome") ?? ""
                )
            )

        case "diff":
            return .diff(
                text: raw.string("diff_text") ?? "",
                added: raw.int("added") ?? 0,
                removed: raw.int("removed") ?? 0
            )

        case "approval_cancel":
            return .approvalCancelled(id: raw.string("id") ?? "")

        case "approval_request":
            return .approvalRequest(
                AgentEvent.ApprovalRequest(
                    id: raw.string("id") ?? "",
                    name: raw.string("name") ?? "",
                    target: raw.string("target") ?? "",
                    reason: raw.string("reason") ?? "",
                    dangerous: raw.string("dangerous") ?? "",
                    preview: raw.string("preview") ?? "",
                    previewKind: raw.string("preview_kind") ?? ""
                )
            )

        case "todos":
            let items = raw.array("items").enumerated().map { index, value -> AgentEvent.TodoItem in
                let fields = value.objectValue
                let identifier = fields.string("id") ?? ""
                return AgentEvent.TodoItem(
                    id: identifier.isEmpty ? "todo-\(index)" : identifier,
                    content: fields.string("content") ?? "",
                    status: fields.string("status") ?? "pending",
                    glyph: fields.string("glyph") ?? "",
                    owner: fields.string("owner") ?? ""
                )
            }
            return .todos(items)

        case "changes":
            let rows = raw.array("stats").map { value -> AgentEvent.ChangeRow in
                let fields = value.objectValue
                return AgentEvent.ChangeRow(
                    path: fields.string("path") ?? "",
                    added: fields.int("added") ?? 0,
                    removed: fields.int("removed") ?? 0
                )
            }
            return .changes(rows)

        case "plan_review":
            return .planReview(plan: raw.string("plan") ?? "")

        case "usage":
            return .usage(
                total: raw.int("total"),
                contextPercentLeft: raw.int("context_pct_left"),
                window: raw.int("window")
            )

        case "working":
            return .working(active: raw.bool("active") ?? false)

        case "task_begin":
            return .taskBegin(text: raw.string("text") ?? "")

        case "task_end":
            return .taskEnd(
                stopped: raw.bool("stopped") ?? false,
                cancelled: raw.bool("cancelled") ?? false
            )

        case "stopping":
            return .stopping

        case "final":
            return .final(completion(raw))

        case "incomplete":
            return .incomplete(completion(raw))

        case "note":
            return .note(raw.string("msg") ?? "")

        case "error":
            return .error(raw.string("msg") ?? "")

        case "llm_failure":
            return .llmFailure(
                message: raw.string("msg") ?? "",
                configurationError: raw.bool("configuration_error") ?? false
            )

        case "queued":
            return .queued(text: raw.string("text") ?? "")

        case "echo_user":
            return .echoUser(text: raw.string("text") ?? "")

        case "attachments":
            let items = raw.array("items").map { value -> AgentEvent.Attachment in
                let fields = value.objectValue
                return AgentEvent.Attachment(
                    relativePath: fields.string("relative_path") ?? "",
                    agentPath: fields.string("agent_path") ?? "",
                    size: fields.int("size") ?? 0
                )
            }
            return .attachments(items)

        case "pong":
            return .pong(echo: raw.string("echo") ?? "")

        case "exit":
            return .exit(code: raw.int("code") ?? 0)

        case "rule":
            return .rule

        default:
            return .unknown(type: type)
        }
    }

    private func completion(_ raw: [String: JSONValue]) -> AgentEvent.Completion {
        AgentEvent.Completion(
            text: raw.string("text") ?? "",
            turns: raw.int("turns") ?? 0,
            toolCalls: raw.int("tool_calls") ?? 0,
            stoppedBy: raw.string("stopped_by") ?? ""
        )
    }
}

// MARK: - Field access

private extension [String: JSONValue] {
    func string(_ key: String) -> String? {
        guard case .string(let value)? = self[key] else { return nil }
        return value
    }

    func int(_ key: String) -> Int? {
        switch self[key] {
        case .integer(let value): return value
        case .number(let value): return Int(value)
        default: return nil
        }
    }

    func bool(_ key: String) -> Bool? {
        guard case .boolean(let value)? = self[key] else { return nil }
        return value
    }

    func object(_ key: String) -> [String: JSONValue] {
        guard case .object(let value)? = self[key] else { return [:] }
        return value
    }

    func array(_ key: String) -> [JSONValue] {
        guard case .array(let value)? = self[key] else { return [] }
        return value
    }
}

private extension JSONValue {
    var objectValue: [String: JSONValue] {
        if case .object(let value) = self { return value }
        return [:]
    }
}
