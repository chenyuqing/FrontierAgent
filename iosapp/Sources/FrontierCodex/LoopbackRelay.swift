import Foundation
import Network
import FrontierCore

public struct RelayRequest: Sendable {
    public let body: Data
    public let headers: [String: String]
    /// Strict one-request HTTP parser: bounded content-length, no request smuggling.
    public static func parse(_ data: Data, token: String) throws -> RelayRequest? {
        guard data.count <= 1_081_344 else { throw FAError("CLI 请求过大") }
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            guard data.count <= 32_768 else { throw FAError("CLI 请求头过大") }; return nil
        }
        guard end.lowerBound <= 32_768, let header = String(data: data[..<end.lowerBound], encoding: .utf8) else { throw FAError("CLI 请求头无效") }
        let lines = header.components(separatedBy: "\r\n")
        guard lines.first == "POST /v1/responses HTTP/1.1" else { throw FAError("CLI 请求路径未开放") }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { throw FAError("CLI 请求头格式无效") }
            let key = line[..<colon].lowercased(), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, key.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }), headers[key] == nil,
                  !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { throw FAError("CLI 请求头重复或无效") }
            headers[key] = value
        }
        guard headers["authorization"] == "Bearer " + token, headers["transfer-encoding"] == nil,
              headers["content-encoding"] == nil, headers["expect"] == nil,
              let rawLength = headers["content-length"], !rawLength.isEmpty, rawLength.utf8.allSatisfy({ (48...57).contains($0) }),
              let length = Int(rawLength), length > 0, length <= 1_048_576 else { throw FAError("CLI 本地请求认证或长度无效") }
        let remaining = data.count - end.upperBound
        guard remaining <= length else { throw FAError("CLI 发送了多余请求数据") }
        guard remaining == length else { return nil }
        let body = Data(data[end.upperBound...])
        guard let value = try? JSONValue(data: body), case .object = value, value["stream"] == true else { throw FAError("CLI 请求不是 Responses 流式格式") }
        return RelayRequest(body: body, headers: headers)
    }
    public func upstream(target: URL, key: String) throws -> URLRequest {
        // Codex 0.130 always advertises update_plan even with shell/MCP disabled.
        // FA owns all actions: enforce no native CLI tools at the provider boundary,
        // preserving model, input, identity headers and the CLI's output schema.
        var payload = try JSONValue(data: body)
        payload["tools"] = []; payload["tool_choice"] = "none"; payload["parallel_tool_calls"] = false
        var request = URLRequest(url: target); request.httpMethod = "POST"; request.httpBody = try payload.data(); request.timeoutInterval = 180
        // Preserve genuine CLI identity headers; credentials are supplied by native code only.
        for (name, value) in headers where name == "user-agent" || name == "originator" || name == "openai-beta" || name == "session_id" || name == "conversation_id" || name == "thread_id" || name == "x-client-request-id" || name.hasPrefix("x-codex-") || name.hasPrefix("x-openai-") {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        return request
    }
}
private final class RelayRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
private struct RelayIssue: Error { let message: String }

/// Observe SSE boundaries without accepting partial text as a completed answer.
package struct RelayStreamMonitor {
    package init() {}
    private var line = Data()
    private var event = Data()
    package private(set) var completed = false
    package mutating func consume(_ byte: UInt8) throws {
        guard line.count < 1_048_576 else { throw RelayIssue(message: "模型返回的单条事件过大，请缩小任务后重试") }
        if byte != 10 { line.append(byte); return }
        if line.last == 13 { line.removeLast() }
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty { try finishEvent(); return }
        if line.starts(with: Data("data:".utf8)) {
            var value = line.dropFirst(5); if value.first == 32 { value = value.dropFirst() }
            guard event.count + value.count < 1_048_576 else { throw RelayIssue(message: "模型返回的单条事件过大，请缩小任务后重试") }
            if !event.isEmpty { event.append(10) }; event.append(contentsOf: value)
        }
    }
    private mutating func finishEvent() throws {
        defer { event.removeAll(keepingCapacity: true) }
        guard !event.isEmpty, event != Data("[DONE]".utf8) else { return }
        guard let value = try? JSONValue(data: event), case .object = value else {
            throw RelayIssue(message: "服务商返回了损坏的 Responses 事件，请检查接口兼容性")
        }
        switch value["type"].string {
        case "response.completed":
            guard value["response"]["status"] == "completed" else { throw RelayIssue(message: "服务商未完整完成回答，请重试或调整输出限制") }
            completed = true
        case "response.failed", "response.incomplete", "error":
            throw RelayIssue(message: "服务商中断了模型回答，请检查模型状态或输出限制后重试")
        default: break
        }
    }
    package mutating func finish() throws {
        // Some compatible services omit the final blank line at EOF.
        if !line.isEmpty { try consume(10) }; try finishEvent()
        guard completed else { throw RelayIssue(message: "模型响应在完成前中断，本轮未执行工具；请重试") }
    }
}
/// A loopback-only relay with a new unguessable token for every CLI invocation.
/// Upstream TLS uses the operating system trust store; redirects are never followed.
@MainActor public final class LoopbackRelay {
    public let token = UUID().uuidString + UUID().uuidString
    private let target: URL
    private let key: String
    private let configuration: URLSessionConfiguration
    private var listener: NWListener?
    private var clients: [UUID: NWConnection] = [:]
    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var readTimeouts: [UUID: Task<Void, Never>] = [:]
    private var ready: CheckedContinuation<NWEndpoint.Port, Error>?
    private var startupTimeout: Task<Void, Never>?
    private var started = false
    private var session: URLSession?
    public private(set) var lastStatus: Int?
    public private(set) var lastFailure: String?
    public private(set) var lastNetworkError: URLError.Code?
    package var diagnostic: ((String) -> Void)?
    public convenience init(settings: ConnectionSettings, key: String) throws {
        try self.init(settings: settings, key: key, configuration: .ephemeral)
    }
    package init(settings: ConnectionSettings, key: String, configuration: URLSessionConfiguration) throws {
        guard !key.trimmed.isEmpty, !key.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { throw FAError("请填写有效 API Key") }
        self.target = try Endpoint.model(settings.endpoint, transport: .responses); self.key = key.trimmed; self.configuration = configuration
    }
    public func start() async throws -> URL {
        try Task.checkCancellation()
        guard !started else { throw FAError("CLI 本地连接不能重复启动，请新建调用") }
        started = true
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters); self.listener = listener
        let config = configuration.copy() as! URLSessionConfiguration
        // Keep a 3-minute idle limit, but do not kill an active reasoning stream at 3 minutes.
        config.urlCache = nil; config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 180; config.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: config, delegate: RelayRedirectPolicy(), delegateQueue: nil)
        listener.newConnectionHandler = { [weak self] connection in Task { @MainActor in self?.accept(connection) } }
        do {
        let port: NWEndpoint.Port = try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation { continuation in
            self.ready = continuation
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let continuation = self.ready else { return }
                    switch state {
                    case .ready:
                        self.ready = nil; self.startupTimeout?.cancel(); self.startupTimeout = nil
                        if let port = listener?.port { continuation.resume(returning: port) } else { continuation.resume(throwing: FAError("无法建立 CLI 本地连接")) }
                    case .failed, .cancelled:
                        self.ready = nil; self.startupTimeout?.cancel(); self.startupTimeout = nil
                        continuation.resume(throwing: FAError("无法建立 CLI 本地连接"))
                    default: break
                    }
                }
            }
            self.startupTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard let self, let continuation = self.ready else { return }
                self.ready = nil; continuation.resume(throwing: FAError("建立 CLI 本地连接超时，请重试")); self.stop()
            }
            listener.start(queue: .main)
          }
        } onCancel: { Task { @MainActor [weak self] in self?.stop() } }
        try Task.checkCancellation()
        return URL(string: "http://127.0.0.1:\(port.rawValue)/v1")!
        } catch { stop(); throw error }
    }
    public func stop() {
        if let continuation = ready { ready = nil; continuation.resume(throwing: CancellationError()) }
        startupTimeout?.cancel(); startupTimeout = nil
        listener?.stateUpdateHandler = nil; listener?.newConnectionHandler = nil
        listener?.cancel(); listener = nil
        for job in jobs.values { job.cancel() }; jobs.removeAll()
        for job in readTimeouts.values { job.cancel() }; readTimeouts.removeAll()
        for connection in clients.values { connection.cancel() }; clients.removeAll()
        session?.invalidateAndCancel(); session = nil
    }
    private func accept(_ connection: NWConnection) {
        guard listener != nil, clients.count < 4 else { connection.cancel(); return }
        let id = UUID(); clients[id] = connection
        connection.start(queue: .main)
        readTimeouts[id] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)); self?.close(id) } catch {}
        }
        read(connection, id: id, buffer: Data())
    }
    private func read(_ connection: NWConnection, id: UUID, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, self.clients[id] != nil else { return }
                var accumulated = buffer; if let data { accumulated.append(data) }
                do {
                    if let request = try RelayRequest.parse(accumulated, token: self.token) {
                        self.readTimeouts.removeValue(forKey: id)?.cancel()
                        self.jobs[id] = Task { [weak self] in
                            guard let self else { return }
                            defer { self.close(id) }
                            do { try await self.forward(request, to: connection) }
                            catch {
                                if !Task.isCancelled {
                                    self.lastFailure = Self.describe(error)
                                    self.lastNetworkError = (error as? URLError)?.code
                                }
                                self.diagnostic?("Relay upstream: " + (self.lastFailure ?? "已停止"))
                            }
                        }
                    } else if done || error != nil { self.close(id) }
                    else { self.read(connection, id: id, buffer: accumulated) }
                } catch { self.diagnostic?("Relay parse: " + safeError(error) + " headers=" + String(decoding: accumulated.prefix(32768), as: UTF8.self).components(separatedBy: "\r\n\r\n")[0].components(separatedBy: "\r\n").map { $0.components(separatedBy: ":")[0] }.joined(separator: ",")); self.close(id) }
            }
        }
    }
    private static func describe(_ error: Error) -> String {
        if let issue = error as? RelayIssue { return issue.message }
        if let error = error as? URLError {
            switch error.code {
            case .timedOut: return "模型接口等待超时，请检查网络后重试"
            case .notConnectedToInternet: return "当前网络不可用，恢复网络后可继续研究"
            case .networkConnectionLost: return "与模型服务的连接中断，研究进度已保存，可点击重试继续"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: return "无法连接模型接口，请检查服务商地址和网络"
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                return "模型接口的安全连接验证失败，请检查 HTTPS 地址和设备时间"
            default: break
            }
        }
        return "模型连接意外结束，本轮未执行工具；请重试"
    }
    private static func statusMessage(_ status: Int) -> String {
        let suggestion: String
        switch status {
        case 401: suggestion = "请检查 API Key 是否有效"
        case 403: suggestion = "请检查账号权限及服务商对 CLI 版本的要求"
        case 404: suggestion = "请检查接口地址、模型名称和 Responses 支持"
        case 429: suggestion = "请求受到限制，请检查额度或稍后重试"
        case 300...399: suggestion = "接口发生重定向，请填写最终的 HTTPS 接口地址"
        case 500...599: suggestion = "服务商暂时异常，请稍后重试"
        default: suggestion = "请检查模型、Responses 和结构化输出支持"
        }
        return "模型接口返回 HTTP \(status)，\(suggestion)"
    }
    private func close(_ id: UUID) {
        clients.removeValue(forKey: id)?.cancel()
        jobs.removeValue(forKey: id)
        readTimeouts.removeValue(forKey: id)?.cancel()
    }
    private func send(_ bytes: Data, on connection: NWConnection) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if error != nil { continuation.resume(throwing: FAError("CLI 本地连接已结束")) } else { continuation.resume() }
            })
        }
    }
    private func forward(_ parsed: RelayRequest, to connection: NWConnection) async throws {
        guard let session else { throw CancellationError() }
        let (bytes, response) = try await session.bytes(for: try parsed.upstream(target: target, key: key))
        guard let http = response as? HTTPURLResponse else { throw RelayIssue(message: "模型接口响应无效") }
        lastStatus = http.statusCode
        guard http.statusCode == 200 else {
            lastFailure = Self.statusMessage(http.statusCode)
            let body = Data("{\"error\":{\"message\":\"Provider returned HTTP \(http.statusCode)\"}}".utf8)
            try await send(Data("HTTP/1.1 \(http.statusCode) Error\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body, on: connection)
            return
        }
        guard http.mimeType?.lowercased() == "text/event-stream" else { throw RelayIssue(message: "服务商没有返回 Responses 事件流，请检查接口地址及流式响应支持") }
        try await send(Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8), on: connection)
        var chunk = Data(); var total = 0; var monitor = RelayStreamMonitor()
        for try await byte in bytes {
            total += 1
            guard total <= 8_388_608 else { throw RelayIssue(message: "模型事件流超过 8 MB，请缩小任务后重试") }
            try monitor.consume(byte)
            chunk.append(byte)
            if byte == 10 || chunk.count >= 8192 { try await send(chunk, on: connection); chunk.removeAll(keepingCapacity: true) }
        }
        try monitor.finish()
        if !chunk.isEmpty { try await send(chunk, on: connection) }
    }
}
