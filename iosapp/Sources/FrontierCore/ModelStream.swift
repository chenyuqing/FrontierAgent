import Foundation

public enum ModelEvent: Sendable {
    /// A complete current preview, never tool parameters or private reasoning.
    case text(String)
    case reset
}

/// A bounded SSE decoder. Only a validated terminal response can become executable tools.
public struct ModelStreamDecoder: Sendable {
    private let transport: ConnectionSettings.Transport
    private var buffer = Data()
    private var eventLines: [String] = []
    private var total = 0
    private var message: JSONValue = ["role": "assistant", "content": ""]
    private var calls: [Int: JSONValue] = [:]
    private var finish: String?
    private var response: JSONValue?
    private var done = false
    public private(set) var text = ""
    public init(transport: ConnectionSettings.Transport) { self.transport = transport }
    public mutating func append(_ byte: UInt8) throws {
        total += 1
        guard total <= 2_097_152 else { throw FAError("接口返回超过 2 MB") }
        if byte == 10 {
            guard let line = String(data: buffer, encoding: .utf8) else { throw FAError("流式响应编码无效") }
            buffer.removeAll(keepingCapacity: true)
            try lineReceived(line.hasSuffix("\r") ? String(line.dropLast()) : line)
        } else { buffer.append(byte) }
    }
    private mutating func lineReceived(_ line: String) throws {
        if line.isEmpty {
            guard !eventLines.isEmpty else { return }
            let payload = eventLines.joined(separator: "\n"); eventLines = []
            if payload == "[DONE]" { done = true; return }
            guard !done else { throw FAError("流式结束后返回了额外数据") }
            let value = try JSONValue(json: payload)
            if value["error"] != .null || ["error", "response.failed", "response.incomplete"].contains(value["type"].string) { throw FAError("模型流式响应未完整完成，请重试或检查服务商") }
            if transport == .responses {
                if value["type"].string == "response.output_text.delta" { text += value["delta"].string }
                if value["type"].string == "response.completed" { response = value["response"]; done = true }
            } else {
                guard let choice = value["choices"].array.first else { return } // usage-only event
                if choice["index"] != .null && choice["index"].int != 0 { throw FAError("仅支持一个流式回答") }
                guard finish == nil else { throw FAError("模型结束后仍返回内容") }
                let delta = choice["delta"]
                text += delta["content"].string; message["content"] = .string(text)
                for key in ["reasoning_content", "reasoning"] where delta[key] != .null {
                    guard case .string(let fragment) = delta[key] else { throw FAError("不支持的流式推理字段格式") }
                    message[key] = .string(message[key].string + fragment)
                }
                for raw in delta["tool_calls"].array {
                    guard case .number(let number) = raw["index"], number >= 0, number < 8, number.rounded() == number else { throw FAError("流式工具编号无效") }
                    let index = Int(number)
                    var call = calls[index] ?? ["id": "", "type": "function", "function": ["name": "", "arguments": ""]]
                    if raw["type"] != .null && raw["type"].string != "function" { throw FAError("不支持的工具类型") }
                    call["id"] = .string(call["id"].string + raw["id"].string)
                    var function = call["function"]
                    function["name"] = .string(function["name"].string + raw["function"]["name"].string)
                    function["arguments"] = .string(function["arguments"].string + raw["function"]["arguments"].string)
                    call["function"] = function; calls[index] = call
                }
                if choice["finish_reason"] != .null { finish = choice["finish_reason"].string }
            }
        } else if line.hasPrefix("data:") {
            var data = String(line.dropFirst(5)); if data.hasPrefix(" ") { data.removeFirst() }; eventLines.append(data)
        }
    }
    public mutating func result() throws -> ModelReply {
        // Require framed events; truncated final JSON/UTF-8 must never execute.
        guard buffer.isEmpty, eventLines.isEmpty else { throw FAError("流式响应中断，本轮工具未执行") }
        if transport == .responses {
            guard let response else { throw FAError("Responses 流式响应缺少完成事件") }
            return try ModelCodec.reply(response, transport: .responses)
        }
        guard done, let finish, ["stop", "tool_calls"].contains(finish) else { throw FAError("流式回答被截断或未完整结束，本轮工具未执行") }
        if !calls.isEmpty { message["tool_calls"] = .array(calls.keys.sorted().map { calls[$0]! }) }
        return try ModelCodec.reply(["choices": [["finish_reason": .string(finish), "message": message]]], transport: .chatCompletions)
    }
}
