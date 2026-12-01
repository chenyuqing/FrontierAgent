import Foundation

/// A prior session that can be resumed.
///
/// Discovered by reading `session.json` from each run directory. The runtime
/// rewrites that file after every turn, but its write is best-effort and
/// swallows failures — so presence of the file on disk is the only trustworthy
/// signal that a run is resumable. Never assume one exists.
public struct ResumableSession: Identifiable, Sendable, Equatable {
    public let id: String
    public let mode: String
    public let name: String
    public let messageCount: Int
    public let modifiedAt: Date

    public var displayName: String {
        name.isEmpty ? id : name
    }

    public init(
        id: String,
        mode: String,
        name: String,
        messageCount: Int,
        modifiedAt: Date,
        runDirectory: URL
    ) {
        self.id = id
        self.mode = mode
        self.name = name
        self.messageCount = messageCount
        self.modifiedAt = modifiedAt
        self.runDirectory = runDirectory
    }

    /// Directory holding this run: checkpoint, trace, and outputs.
    public let runDirectory: URL

    /// The run's outputs folder, if it has one with anything in it.
    ///
    /// Returns nil for an empty folder so the UI can disable "Reveal" rather than
    /// opening a window onto nothing.
    public var outputsDirectory: URL? {
        let outputs = runDirectory.appendingPathComponent("outputs")
        let manager = FileManager.default
        guard manager.fileExists(atPath: outputs.path) else { return nil }
        let contents = try? manager.contentsOfDirectory(atPath: outputs.path)
        return (contents?.isEmpty ?? true) ? nil : outputs
    }

    /// Reads every resumable session under `workingDirectory`, newest first.
    ///
    /// Mirrors the runtime's own `list_saved_sessions`: glob the runs root, sort
    /// by modification time descending.
    public static func discover(in workingDirectory: URL) -> [ResumableSession] {
        let runsRoot = workingDirectory
            .appendingPathComponent(".apodex")
            .appendingPathComponent("runs")

        let fileManager = FileManager.default
        guard let directories = try? fileManager.contentsOfDirectory(
            at: runsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return directories
            .compactMap { read(from: $0) }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    /// Reads one run directory, or nil if it holds no usable checkpoint.
    public static func read(from runDirectory: URL) -> ResumableSession? {
        load(runDirectory: runDirectory, fileManager: .default)
    }

    private static func load(
        runDirectory: URL, fileManager: FileManager
    ) -> ResumableSession? {
        let checkpoint = runDirectory.appendingPathComponent("session.json")
        guard fileManager.fileExists(atPath: checkpoint.path),
              let data = try? Data(contentsOf: checkpoint),
              let object = try? JSONDecoder().decode([String: JSONValue].self, from: data)
        else {
            return nil
        }

        guard case .string(let sessionID)? = object["session_id"], !sessionID.isEmpty else {
            return nil
        }

        let modified = (try? checkpoint.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? Date.distantPast

        var messages = 0
        if case .array(let history)? = object["history"] {
            messages = history.count
        }
        var mode = ""
        if case .string(let value)? = object["mode"] { mode = value }
        var name = ""
        if case .string(let value)? = object["name"] { name = value }

        return ResumableSession(
            id: sessionID,
            mode: mode,
            name: name,
            messageCount: messages,
            modifiedAt: modified,
            runDirectory: runDirectory
        )
    }

    // MARK: - Mutation

    /// Restore the selected conversation, including messages older than the
    /// model's compacted context. System instructions stay outside the UI.
    public func restoreTranscript(_ transcript: Transcript) throws {
        let data = try Data(contentsOf: runDirectory.appendingPathComponent("session.json"))
        let state = try JSONDecoder().decode([String: JSONValue].self, from: data)
        guard state["session_id"]?.stringValue == id else {
            throw SessionError.malformedCheckpoint(path: runDirectory.path)
        }
        let display = state["display_history"]?.arrayValue ?? []
        let history = display.isEmpty ? state["history"]?.arrayValue ?? [] : display
        transcript.clear()
        for message in history {
            guard case .object(let fields) = message else { continue }
            let role = fields["role"]?.stringValue ?? ""
            let content = fields["content"]?.stringValue
                ?? (fields["content"]?.arrayValue ?? []).compactMap { block -> String? in
                    guard case .object(let value) = block else { return nil }
                    return value["text"]?.stringValue
                }.joined(separator: "\n")
            switch role {
            case "user": transcript.append(kind: .user, text: content)
            case "assistant":
                if !content.isEmpty { transcript.append(kind: .assistant, text: content) }
            case "tool":
                transcript.appendToolResult(name: fields["name"]?.stringValue ?? "tool",
                    callID: fields["tool_call_id"]?.stringValue ?? "", result: content,
                    isError: fields["is_error"]?.boolValue ?? false, milliseconds: 0)
            default: break
            }
        }
    }

    /// Writes a display name into the checkpoint.
    ///
    /// Edits only the `name` key and rewrites the rest verbatim, because the
    /// checkpoint holds the full conversation — re-encoding through a lossy model
    /// would destroy history the runtime needs to resume. Written to a temporary
    /// file and moved into place so an interrupted write cannot truncate a session
    /// that was otherwise fine.
    public func rename(to newName: String) throws {
        let checkpoint = runDirectory.appendingPathComponent("session.json")
        let data = try Data(contentsOf: checkpoint)
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SessionError.malformedCheckpoint(path: checkpoint.path)
        }
        object["name"] = newName

        let updated = try JSONSerialization.data(
            withJSONObject: object, options: [.withoutEscapingSlashes]
        )
        let temporary = runDirectory.appendingPathComponent("session.json.tmp")
        try updated.write(to: temporary)
        _ = try FileManager.default.replaceItemAt(checkpoint, withItemAt: temporary)
    }

    /// Deletes the whole run directory.
    ///
    /// Destructive and not recoverable: this removes the checkpoint, the trace, and
    /// any deliverables in `outputs/`. Callers must confirm with the user first.
    public func delete() throws {
        try FileManager.default.removeItem(at: runDirectory)
    }

    /// Approximate on-disk size, for the delete confirmation.
    ///
    /// Best-effort: an unreadable subtree contributes nothing rather than failing,
    /// since this only informs a prompt.
    public var diskSize: Int64 {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: runDirectory,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey],
            options: []
        ) else { return 0 }

        var total: Int64 = 0
        for case let url as URL in enumerator {
            let size = (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?
                .totalFileAllocatedSize
            total += Int64(size ?? 0)
        }
        return total
    }
}

public enum SessionError: Error, CustomStringConvertible {
    case malformedCheckpoint(path: String)

    public var description: String {
        switch self {
        case .malformedCheckpoint(let path):
            return "\(path) is not a readable checkpoint."
        }
    }
}
