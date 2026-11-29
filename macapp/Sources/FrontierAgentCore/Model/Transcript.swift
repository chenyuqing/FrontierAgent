import Foundation

/// The conversation, as displayable entries.
///
/// Two bounds keep a long run from growing without limit, which is the memory
/// risk specific to this design:
///
/// 1. **Deltas are coalesced.** A streaming turn arrives as hundreds of
///    fragments. They are appended into the open entry's buffer, not stored as
///    entries, so a 40-turn run holds tens of entries rather than tens of
///    thousands of strings.
/// 2. **Entries are capped.** Past `maximumEntries`, the oldest are dropped and
///    replaced by one elision marker. Tool results are also truncated on the way
///    in — a `bash` dump can be megabytes, and the full text is on disk in the
///    trace either way.
@Observable
public final class Transcript {
    public struct Entry: Identifiable, Sendable {
        public enum Kind: Sendable, Equatable {
            case user
            case thinking
            case assistant
            case toolCall(name: String, callID: String, dangerous: Bool)
            case toolResult(name: String, callID: String, isError: Bool, milliseconds: Int)
            case diff(added: Int, removed: Int)
            case note
            case error
            case elision(dropped: Int)
            case final(stoppedBy: String)
        }

        public let id: UUID
        public let kind: Kind
        public internal(set) var text: String
        public let createdAt: Date
        /// The attempt that produced this entry, for streamed text. Retained so a
        /// discarded attempt's output can be removed when the runtime says so.
        public internal(set) var attemptID: String?

        init(kind: Kind, text: String, attemptID: String? = nil) {
            self.id = UUID()
            self.kind = kind
            self.text = text
            self.createdAt = Date()
            self.attemptID = attemptID
        }
    }

    /// Longest tool result retained in memory. Beyond this the entry is truncated
    /// with a marker; the full output is in the run's `trace.jsonl`.
    public static let maximumToolResultCharacters = 8_000
    /// Longest a single streamed entry may grow before it stops accumulating.
    /// A reasoning runaway can emit far more than a person will read.
    public static let maximumStreamedCharacters = 200_000

    public private(set) var entries: [Entry] = []
    private let maximumEntries: Int

    /// Index of the entry currently accumulating deltas, per channel.
    private var openThinkingIndex: Int?
    private var openAssistantIndex: Int?

    public init(maximumEntries: Int = 2_000) {
        self.maximumEntries = maximumEntries
    }

    // MARK: - Streaming

    /// Appends a streamed fragment, coalescing into the open entry for `channel`.
    public func appendDelta(_ text: String, channel: AgentEvent.Channel, attemptID: String) {
        guard !text.isEmpty else { return }
        let openIndex = channel == .thinking ? openThinkingIndex : openAssistantIndex

        if let index = openIndex, index < entries.count,
           entries[index].attemptID == attemptID {
            guard entries[index].text.count < Self.maximumStreamedCharacters else { return }
            entries[index].text += text
            return
        }

        let kind: Entry.Kind = channel == .thinking ? .thinking : .assistant
        entries.append(Entry(kind: kind, text: text, attemptID: attemptID))
        let index = entries.count - 1
        if channel == .thinking {
            openThinkingIndex = index
        } else {
            openAssistantIndex = index
        }
        enforceBound()
    }

    /// Closes the open streamed entries so the next delta starts a new one.
    public func endStreaming() {
        openThinkingIndex = nil
        openAssistantIndex = nil
    }

    /// Removes text from an attempt the runtime discarded.
    ///
    /// The engine resamples after a runaway or a truncated completion, and the
    /// superseded text would otherwise stay on screen — the same answer twice.
    public func discardAttempt(_ attemptID: String) {
        entries.removeAll { $0.attemptID == attemptID }
        openThinkingIndex = nil
        openAssistantIndex = nil
    }

    // MARK: - Discrete entries

    public func append(kind: Entry.Kind, text: String) {
        endStreaming()
        entries.append(Entry(kind: kind, text: text))
        enforceBound()
    }

    public func appendToolResult(
        name: String, callID: String, result: String, isError: Bool, milliseconds: Int
    ) {
        var body = result
        if body.count > Self.maximumToolResultCharacters {
            let dropped = body.count - Self.maximumToolResultCharacters
            body = String(body.prefix(Self.maximumToolResultCharacters))
                + "\n… \(dropped) more characters — full output is in trace.jsonl"
        }
        append(
            kind: .toolResult(
                name: name, callID: callID, isError: isError, milliseconds: milliseconds
            ),
            text: body
        )
    }

    public func clear() {
        entries.removeAll(keepingCapacity: false)
        openThinkingIndex = nil
        openAssistantIndex = nil
    }

    // MARK: - Bounds

    /// Drops the oldest entries once the cap is exceeded, leaving one marker.
    ///
    /// Adjacent elisions are merged so a long run accumulates one marker, not a
    /// growing list of them.
    private func enforceBound() {
        guard entries.count > maximumEntries else { return }
        let overflow = entries.count - maximumEntries
        let removed = entries.prefix(overflow)
        let alreadyDropped = removed.reduce(0) { total, entry in
            if case .elision(let dropped) = entry.kind { return total + dropped }
            return total + 1
        }
        entries.removeFirst(overflow)
        entries.insert(
            Entry(
                kind: .elision(dropped: alreadyDropped),
                text: "\(alreadyDropped) earlier entries hidden"
            ),
            at: 0
        )
        // Indices shifted; reopening on the next delta is cheaper than fixing up.
        openThinkingIndex = nil
        openAssistantIndex = nil
    }
}
