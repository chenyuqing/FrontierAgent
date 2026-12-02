import Foundation

public struct ToolCall: Codable, Sendable {
    public var id: String; public var name: String; public var arguments: String
    public init(id: String, name: String, arguments: String) { self.id = id; self.name = name; self.arguments = arguments }
    public var json: JSONValue { ["id": .string(id), "type": "function", "function": ["name": .string(name), "arguments": .string(arguments)]] }
}
public struct ModelReply: Sendable {
    public var text: String; public var calls: [ToolCall]; public var message: JSONValue
    public init(text: String = "", calls: [ToolCall] = [], message: JSONValue? = nil) {
        self.text = text; self.calls = calls
        var result: JSONValue = ["role": "assistant", "content": .string(text)]
        if !calls.isEmpty { result["tool_calls"] = .array(calls.map(\.json)) }
        self.message = message ?? result
    }
}
@MainActor public protocol ModelServing {
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply
    func complete(history: [JSONValue], system: String, tools: [JSONValue], onEvent: @escaping @MainActor (ModelEvent) -> Void) async throws -> ModelReply
}
public extension ModelServing {
    func complete(history: [JSONValue], system: String, tools: [JSONValue], onEvent: @escaping @MainActor (ModelEvent) -> Void) async throws -> ModelReply {
        try await complete(history: history, system: system, tools: tools)
    }
}
public enum ModelCodec {
    /// Provider-specific reasoning IDs cannot be replayed into another model/provider.
    public static func portableHistory(_ history: [JSONValue]) -> [JSONValue] {
        history.map { item in .object(item.object.filter { ["role", "content", "tool_calls", "tool_call_id", "name"].contains($0.key) }) }
    }
    public static func text(_ content: JSONValue) -> String {
        if case .string(let value) = content { return value }
        return content.array.compactMap { block -> String? in
            let type = block["type"].string
            return ["text", "output_text"].contains(type) ? block["text"].string : nil
        }.joined(separator: "\n")
    }
    public static func request(settings: ConnectionSettings, history: [JSONValue], system: String, tools: [JSONValue]) throws -> JSONValue {
        guard !settings.model.trimmed.isEmpty, settings.model.count <= 200 else { throw FAError("请填写有效模型名称") }
        var result: JSONValue = ["model": .string(settings.model.trimmed), "stream": false]
        if settings.transport == .chatCompletions {
            result["messages"] = .array([["role": "system", "content": .string(system)]] + history.map { value in .object(value.object.filter { !$0.key.hasPrefix("_") }) })
            result["max_tokens"] = 8192
            if !tools.isEmpty { result["tools"] = .array(tools); result["tool_choice"] = "auto" }
            if !settings.effort.isEmpty { result["reasoning_effort"] = .string(settings.effort) }
        } else {
            var input: [JSONValue] = []
            for message in history {
                switch message["role"].string {
                case "tool": input.append(["type": "function_call_output", "call_id": message["tool_call_id"], "output": message["content"]])
                case "assistant":
                    if !message["_response_items"].array.isEmpty { input += message["_response_items"].array } else {
                        if !text(message["content"]).isEmpty { input.append(["role": "assistant", "content": .string(text(message["content"]))]) }
                        for call in message["tool_calls"].array { input.append(["type": "function_call", "call_id": call["id"], "name": call["function"]["name"], "arguments": call["function"]["arguments"]]) }
                    }
                default: input.append(["role": message["role"], "content": .string(text(message["content"]))])
                }
            }
            result["instructions"] = .string(system); result["input"] = .array(input); result["store"] = false
            result["max_output_tokens"] = 8192
            result["include"] = ["reasoning.encrypted_content"]
            if !tools.isEmpty {
                result["tools"] = .array(tools.map { item in var t = item["function"]; t["type"] = "function"; t["strict"] = false; return t }); result["tool_choice"] = "auto"
            }
            if !settings.effort.isEmpty { result["reasoning"] = ["effort": .string(settings.effort)] }
        }
        return result
    }
    public static func reply(_ response: JSONValue, transport: ConnectionSettings.Transport) throws -> ModelReply {
        var message: JSONValue; var content: String; var calls: [ToolCall] = []
        if transport == .chatCompletions {
            guard let choice = response["choices"].array.first, !choice["message"].object.isEmpty else { throw FAError("接口没有返回有效消息，请检查接口协议和模型") }
            guard !["length", "content_filter"].contains(choice["finish_reason"].string) else { throw FAError("模型输出被截断或过滤，本轮没有执行，请继续或调整模型") }
            message = choice["message"]; content = text(message["content"])
            for raw in message["tool_calls"].array {
                guard raw["type"].string == "function" else { throw FAError("模型返回了不支持的工具类型") }
                calls.append(ToolCall(id: raw["id"].string, name: raw["function"]["name"].string, arguments: raw["function"]["arguments"].string))
            }
        } else {
            guard response["status"].string == "completed", !response["output"].array.isEmpty else { throw FAError("Responses 请求未完整完成，请确认第三方接口兼容性或稍后继续") }
            let items = response["output"].array
            content = items.filter { $0["type"].string == "message" }.map { text($0["content"]) }.joined(separator: "\n")
            for raw in items where raw["type"].string == "function_call" { calls.append(ToolCall(id: raw["call_id"].string, name: raw["name"].string, arguments: raw["arguments"].string)) }
            message = ["role": "assistant", "_response_items": .array(items)]
            if !calls.isEmpty { message["tool_calls"] = .array(calls.map(\.json)) }
        }
        guard calls.count <= 8, Set(calls.map(\.id)).count == calls.count, calls.allSatisfy({ !$0.id.isEmpty && $0.id.count <= 200 && !$0.name.isEmpty && $0.name.count <= 100 && $0.arguments.count <= 50_000 }) else { throw FAError("模型工具调用格式无效，或单轮超过 8 个工具") }
        // Preserve provider reasoning fields for the next tool round. Never render null or reasoning as the answer.
        message["role"] = "assistant"; message["content"] = .string(content)
        return ModelReply(text: content, calls: calls, message: message)
    }
}
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
@MainActor public final class ModelClient: ModelServing {
    private let settings: ConnectionSettings
    private let key: String
    private let configuration: URLSessionConfiguration
    public init(settings: ConnectionSettings, key: String, configuration: URLSessionConfiguration = .ephemeral) { self.settings = settings; self.key = key; self.configuration = configuration }
    public func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        try await complete(history: history, system: system, tools: tools, onEvent: { _ in })
    }
    public func complete(history: [JSONValue], system: String, tools: [JSONValue], onEvent: @escaping @MainActor (ModelEvent) -> Void) async throws -> ModelReply {
        guard settings.transport != .codexCLI else { throw FAError("内置 CLI 必须经过 CodexCliClient 调用") }
        guard !key.trimmed.isEmpty, !key.contains("\n"), !key.contains("\r") else { throw FAError("请在设置中填写有效 API Key") }
        var request = URLRequest(url: try settings.url()); request.httpMethod = "POST"; request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.setValue("Bearer " + key.trimmed, forHTTPHeaderField: "Authorization")
        var body = try ModelCodec.request(settings: settings, history: history, system: system, tools: tools)
        body["stream"] = .bool(settings.streaming != false)
        request.httpBody = try body.data()
        request.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        let config = configuration.copy() as! URLSessionConfiguration; config.timeoutIntervalForRequest = 120; config.timeoutIntervalForResource = 150
        config.urlCache = nil; config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw FAError("接口返回无效网络响应") }
        guard (200..<300).contains(http.statusCode) else {
            switch http.statusCode {
            case 401, 403: throw FAError("认证失败或没有模型权限，请检查 Key 与模型名称")
            case 429: throw FAError("请求限流或额度不足，请稍后重试并检查账户")
            case 300..<400: throw FAError("接口要求重定向，为保护密钥已停止；请填写最终接口地址")
            default: throw FAError("模型服务返回 HTTP \(http.statusCode)，请检查接口协议或稍后继续")
            }
        }
        guard response.expectedContentLength <= 2_097_152 else { throw FAError("接口返回超过 2 MB") }
        if http.mimeType?.lowercased() == "text/event-stream" {
            var decoder = ModelStreamDecoder(transport: settings.transport)
            var last = ContinuousClock.now; var shown = ""; var count = 0
            do {
                for try await byte in bytes {
                    count += 1; if count % 4096 == 0 { try Task.checkCancellation() }
                    try decoder.append(byte)
                    if byte == 10, shown.isEmpty || last.duration(to: .now) >= .milliseconds(60), decoder.text != shown {
                        shown = decoder.text; last = .now; onEvent(.text(shown))
                    }
                }
                try Task.checkCancellation()
                let reply = try decoder.result()
                if reply.text != shown { onEvent(.text(reply.text)) }
                return reply
            } catch { onEvent(.reset); throw error }
        }
        // Some compatible providers ignore stream=true and return a complete JSON reply.
        var data = Data(); data.reserveCapacity(16_384)
        for try await byte in bytes {
            if data.count % 4096 == 0 { try Task.checkCancellation() }
            guard data.count < 2_097_152 else { throw FAError("接口返回超过 2 MB") }; data.append(byte)
        }
        return try ModelCodec.reply(JSONValue(data: data), transport: settings.transport)
    }
}
