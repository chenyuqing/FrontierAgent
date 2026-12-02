import Foundation

/// Kept separately from protocol history until every call has a terminal result.
/// The session checkpoint atomically commits this journal, transcript and notebook.
public struct PendingToolGroup: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public var call: ToolCall
        public var started = false
        public var fileExisted: Bool?
        public var result: String?
    }
    public var message: JSONValue
    public var entries: [Entry]
    public init(reply: ModelReply) {
        message = reply.message
        entries = reply.calls.map { Entry(call: $0) }
    }
}
