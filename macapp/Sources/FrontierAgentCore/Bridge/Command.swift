import Foundation

/// A command sent to the runtime on its stdin, one JSON object per line.
public enum AgentCommand: Sendable {
    /// Match the shared control channel and Windows client, including newline.
    public static let maximumEncodedBytes = 16 * 1024 * 1024
    /// Start a task, optionally attaching files first.
    case task(text: String, attachments: [String] = [])
    /// Answer a pending approval request. `id` must match the request.
    case approvalResponse(id: String, approved: Bool, feedback: String = "",
                          remember: Bool = false)
    /// Queue an instruction for the next safe turn boundary.
    case steer(text: String)
    /// Ask the current run to land cooperatively at a turn boundary.
    case stop
    /// Ask the process to exit once the current run has landed.
    case shutdown
    /// Change how much gets confirmed, effective from the next tool call.
    ///
    /// Safe to send mid-run. Requests already on screen keep waiting for an
    /// explicit answer — switching to `.auto` does not answer them retroactively.
    case setPermissionMode(PermissionMode)
    case ping(echo: String)

    /// The JSON object to write, as ordered key/value pairs.
    var fields: [(String, JSONValue)] {
        switch self {
        case .task(let text, let attachments):
            var fields: [(String, JSONValue)] = [("t", .string("task")), ("text", .string(text))]
            if !attachments.isEmpty {
                fields.append(("attachments", .array(attachments.map(JSONValue.string))))
            }
            return fields

        case .approvalResponse(let id, let approved, let feedback, let remember):
            return [
                ("t", .string("approval_response")),
                ("id", .string(id)),
                ("approved", .boolean(approved)),
                ("feedback", .string(feedback)),
                ("remember", .boolean(remember)),
            ]

        case .steer(let text):
            return [("t", .string("steer")), ("text", .string(text))]

        case .stop:
            return [("t", .string("stop"))]

        case .shutdown:
            return [("t", .string("shutdown"))]

        case .setPermissionMode(let mode):
            return [("t", .string("set_permission_mode")), ("mode", .string(mode.rawValue))]

        case .ping(let echo):
            return [("t", .string("ping")), ("echo", .string(echo))]
        }
    }

    /// Encodes to a single newline-terminated JSON line.
    ///
    /// Built by hand from `fields` rather than via `JSONEncoder` so the `t` key
    /// leads every line. Nothing requires that ordering, but it makes a captured
    /// stream readable when diagnosing a session.
    public func encodedLine() throws -> Data {
        var object = "{"
        for (index, field) in fields.enumerated() {
            if index > 0 { object += "," }
            object += "\(try Self.encodeString(field.0)):\(try Self.encode(field.1))"
        }
        object += "}\n"
        guard let data = object.data(using: .utf8) else {
            throw EncodingFailure.notUTF8
        }
        guard data.count <= Self.maximumEncodedBytes else {
            throw EncodingFailure.tooLarge
        }
        return data
    }

    enum EncodingFailure: LocalizedError {
        case notUTF8, tooLarge

        var errorDescription: String? {
            switch self {
            case .notUTF8: return "The message could not be encoded as UTF-8."
            case .tooLarge: return "The encoded message exceeds 16 MiB. Shorten it or attach a file; your draft has been kept."
            }
        }
    }

    private static func encode(_ value: JSONValue) throws -> String {
        switch value {
        case .string(let text): return try encodeString(text)
        case .integer(let number): return String(number)
        case .number(let number): return String(number)
        case .boolean(let flag): return flag ? "true" : "false"
        case .null: return "null"
        case .array(let values):
            return "[" + (try values.map(encode).joined(separator: ",")) + "]"
        case .object(let values):
            let body = try values.sorted { $0.key < $1.key }
                .map { "\(try encodeString($0.key)):\(try encode($0.value))" }
                .joined(separator: ",")
            return "{" + body + "}"
        }
    }

    /// JSON-escapes one string via `JSONEncoder`, so escaping rules are the
    /// library's problem rather than a hand-rolled table that misses a case.
    private static func encodeString(_ text: String) throws -> String {
        let data = try JSONEncoder().encode(text)
        guard let encoded = String(data: data, encoding: .utf8) else {
            throw EncodingFailure.notUTF8
        }
        return encoded
    }
}
