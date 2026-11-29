import Foundation
import FrontierCore
import FrontierCodex

enum FaultMode: Sendable { case status(Int), wrongMIME, truncated, interrupted, malformed, pending, network(URLError.Code), completed }
final class FaultState: @unchecked Sendable {
    private let lock = NSLock()
    private var mode = FaultMode.completed
    private var count = 0
    func configure(_ mode: FaultMode) { lock.lock(); defer { lock.unlock() }; self.mode = mode; count = 0 }
    func take() -> FaultMode { lock.lock(); defer { lock.unlock() }; count += 1; return mode }
    var requests: Int { lock.lock(); defer { lock.unlock() }; return count }
}
final class RelayFaultProtocol: URLProtocol, @unchecked Sendable {
    static let state = FaultState()
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fa-fault.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let mode = Self.state.take()
        if case .network(let code) = mode { client?.urlProtocol(self, didFailWithError: URLError(code)); return }
        let status: Int; if case .status(let code) = mode { status = code } else { status = 200 }
        let mime: String; if case .wrongMIME = mode { mime = "application/json" } else { mime = "text/event-stream; charset=utf-8" }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime])!, cacheStoragePolicy: .notAllowed)
        let body: String
        switch mode {
        case .completed: body = "data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\"}}\n\n"
        case .truncated, .interrupted, .pending: body = "data: {\"type\":\"response.created\",\"response\":{\"status\":\"in_progress\"}}\n\n"
        case .malformed: body = "data: {broken-json\n\n"
        default: body = "{\"message\":\"PRIVATE provider detail must never enter user errors\"}"
        }
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        if case .pending = mode { return }
        if case .interrupted = mode { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor func relayFailureChecks(_ t: Checks) async throws {
    func monitor(_ value: String) throws -> Bool {
        var monitor = RelayStreamMonitor()
        for byte in value.utf8 { try monitor.consume(byte) }; try monitor.finish(); return monitor.completed
    }
    try t.expect(monitor(": keepalive\r\ndata: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\"}}\r\n\r\ndata: [DONE]\n\n"), "CRLF and SSE comments")
    try t.expect(monitor("data: {\"type\":\"response.completed\",\ndata: \"response\":{\"status\":\"completed\"}}"), "multiline SSE and EOF without blank line")
    try t.rejects("truncated stream") { _ = try monitor("data: {\"type\":\"response.created\"}\n\n") }
    try t.rejects("DONE without Responses completion") { _ = try monitor("data: [DONE]\n\n") }
    try t.rejects("malformed stream") { _ = try monitor("data: {broken\n\n") }
    try t.rejects("failed event after completion") { _ = try monitor("data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\"}}\n\ndata: {\"type\":\"response.failed\"}\n\n") }
    try t.rejects("incomplete completion status") { _ = try monitor("data: {\"type\":\"response.completed\",\"response\":{\"status\":\"incomplete\"}}\n\n") }
    try t.rejects("oversized SSE line") { _ = try monitor("data: " + String(repeating: "a", count: 1_048_576)) }
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [RelayFaultProtocol.self]
    var settings = ConnectionSettings(); settings.endpoint = "https://fa-fault.invalid/v1"
    func newRelay() throws -> LoopbackRelay { try LoopbackRelay(settings: settings, key: "fixture-key", configuration: config) }
    // Exercise cancellation both before start and during listener startup.
    let preCancelled = try newRelay()
    let early = Task { try await preCancelled.start() }; early.cancel()
    do { _ = try await early.value; throw FAError("pre-cancelled listener started") } catch is CancellationError { t.count += 1 }
    for _ in 0..<3 {
        let relay = try newRelay()
        let start = Task { try await relay.start() }
        await Task.yield(); start.cancel()
        do { _ = try await start.value } catch is CancellationError { } catch { throw error }
        relay.stop()
    }
    t.count += 1
    let relay = try newRelay(); _ = try await relay.start()
    do { _ = try await relay.start(); throw CancellationError() } catch is FAError { t.count += 1 }
    relay.stop(); relay.stop()
    do { _ = try await relay.start(); throw CancellationError() } catch is FAError { t.count += 1 }
    let client = URLSession(configuration: .ephemeral); defer { client.invalidateAndCancel() }
    let cases: [(FaultMode, String?)] = [(.status(401), "API Key"), (.status(403), "权限"), (.status(404), "Responses"), (.status(429), "额度"), (.status(503), "暂时异常"), (.status(302), "重定向"), (.wrongMIME, "事件流"), (.truncated, "中断"), (.interrupted, "连接中断"), (.malformed, "损坏"), (.network(.notConnectedToInternet), "网络不可用"), (.network(.networkConnectionLost), "连接中断"), (.network(.timedOut), "超时"), (.network(.serverCertificateUntrusted), "安全连接"), (.completed, nil)]
    for (mode, expected) in cases {
        RelayFaultProtocol.state.configure(mode)
        let relay = try newRelay(); defer { relay.stop() }
        let url = try await relay.start()
        var request = URLRequest(url: url.appendingPathComponent("responses")); request.httpMethod = "POST"
        request.httpBody = Data("{\"stream\":true,\"input\":[]}".utf8)
        request.setValue("Bearer " + relay.token, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 5
        _ = try? await client.data(for: request)
        try t.expect(RelayFaultProtocol.state.requests == 1, "fault fixture received one authenticated request")
        if case .network(let code) = mode { try t.expect(relay.lastNetworkError == code, "relay preserves typed network error") }
        if case .interrupted = mode { try t.expect(relay.lastNetworkError == .networkConnectionLost, "partial SSE retains recoverable transport error") }
        if let expected { try t.expect(relay.lastFailure?.contains(expected) == true, "specific provider failure: " + expected) }
        else { try t.expect(relay.lastFailure == nil && relay.lastStatus == 200, "completed stream relays successfully") }
        try t.expect(relay.lastFailure?.contains("PRIVATE") != true, "provider detail is not exposed")
    }
}

@MainActor func runtimeRecoveryChecks(runtime: EmbeddedCodex, settings: ConnectionSettings, root: URL) async throws {
    var faults = settings; faults.endpoint = "https://fa-fault.invalid/v1"
    let tools = ToolCatalog.tools(mode: .chat, scope: .documents).filter { $0["function"]["name"] == "set_plan" }
    let history: [JSONValue] = [["role": "user", "content": "Call set_plan with content: recovery check."]]
    RelayFaultProtocol.state.configure(.pending)
    let pending = Task { try await runtime.complete(settings: faults, key: "fixture-key", history: history, system: "Test", tools: tools) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(40))
    while RelayFaultProtocol.state.requests == 0 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
    guard RelayFaultProtocol.state.requests > 0 else { pending.cancel(); _ = try? await pending.value; throw FAError("CLI never reached pending stream") }
    let concurrent = EmbeddedCodex(base: root.appendingPathComponent("runtime"))
    do { _ = try await concurrent.version(); throw CancellationError() }
    catch let error as FAError { guard safeError(error).contains("另一项任务") else { throw error } }
    pending.cancel()
    do { _ = try await pending.value; throw FAError("Cancelled CLI returned a usable answer") } catch is CancellationError { }
    guard try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("runtime/exchange").path).isEmpty else { throw FAError("Cancelled invocation left exchange data") }
    print("PASS: real CLI pending stream cancelled; process-wide concurrency rejected; exchange cleaned.")
    for (mode, expected) in [(FaultMode.status(401), "API Key"), (.truncated, "中断")] {
        RelayFaultProtocol.state.configure(mode)
        do { _ = try await runtime.complete(settings: faults, key: "fixture-key", history: history, system: "Test", tools: tools); throw CancellationError() }
        catch let error as FAError { guard safeError(error).contains(expected) else { throw error } }
    }
    RelayFaultProtocol.state.configure(.network(.networkConnectionLost))
    do {
        _ = try await runtime.complete(settings: faults, key: "fixture-key", history: history, system: "Test", tools: tools)
        throw FAError("Disconnected CLI returned an answer")
    } catch let error as ModelNetworkError {
        guard error.code == .networkConnectionLost, NetworkRecovery.isTransient(error) else { throw error }
    }
    print("PASS: real CLI preserves a recoverable network failure through the relay.")
    FixtureProtocol.state.set([["content":"", "tool_calls":[["name":"set_plan", "arguments_json":"{\"content\":\"recovered\"}"]]]])
    let reply = try await runtime.complete(settings: settings, key: "fixture-key", history: history, system: "Test", tools: tools)
    guard reply.calls.count == 1, reply.calls[0].name == "set_plan", runtime.activity.isEmpty else { throw FAError("CLI did not recover after cancellation and provider errors") }
    let alternate = EmbeddedCodex(base: root.appendingPathComponent("another-runtime"))
    do { _ = try await alternate.version(); throw CancellationError() }
    catch let error as FAError { guard safeError(error).contains("另一个运行目录") else { throw error } }
    print("PASS: real CLI 401 and truncated stream yield useful errors; retry succeeds; changing guest root is rejected.")
}
