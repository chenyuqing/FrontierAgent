import Foundation
import FrontierCore

private final class StreamFixture: URLProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stream.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.path
        if path.contains("json") {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"兼容JSON"}}]}"#.utf8))
            client?.urlProtocolDidFinishLoading(self); return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        let first = "data: {\"choices\":[{\"delta\":{\"content\":\"先看到中文😀\"}}]}\n\n"
        // Split every UTF-8 byte across separate provider deliveries.
        for byte in first.utf8 { client?.urlProtocol(self, didLoad: Data([byte])) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) { [self] in
            lock.lock(); defer { lock.unlock() }
            guard !stopped else { return }
            if !path.contains("truncated") {
                client?.urlProtocol(self, didLoad: Data("data: {\"choices\":[{\"delta\":{\"content\":\"，然后完成\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8))
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { lock.lock(); stopped = true; lock.unlock() }
}

@MainActor func streamingHTTPChecks(_ t: Checks) async throws {
    let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [StreamFixture.self]
    var settings = ConnectionSettings(); settings.endpoint = "https://stream.invalid/v1"; settings.model = "fixture"
    let start = ContinuousClock.now
    var first: Duration?; var partial = ""
    let reply = try await ModelClient(settings: settings, key: "fixture", configuration: configuration).complete(history: [], system: "", tools: []) { event in
        if case .text(let text) = event { if first == nil { first = start.duration(to: .now); partial = text } }
    }
    try t.expect(partial == "先看到中文😀" && first! < start.duration(to: .now), "真实HTTP客户端在结束前发布首段")
    try t.expect(reply.text == "先看到中文😀，然后完成", "真实HTTP客户端拼接分片")
    settings.endpoint = "https://stream.invalid/json"
    let json = try await ModelClient(settings: settings, key: "fixture", configuration: configuration).complete(history: [], system: "", tools: [])
    try t.expect(json.text == "兼容JSON", "兼容忽略流式参数的JSON服务")
    settings.endpoint = "https://stream.invalid/truncated"
    var reset = false
    do {
        _ = try await ModelClient(settings: settings, key: "fixture", configuration: configuration).complete(history: [], system: "", tools: []) { if case .reset = $0 { reset = true } }
        throw FAError("断流不能返回成功")
    } catch { try t.expect(reset, "断流清理预览并返回失败") }
    settings.endpoint = "https://stream.invalid/cancel"
    let client = ModelClient(settings: settings, key: "fixture", configuration: configuration)
    var sawPartial = false
    let task = Task { try await client.complete(history: [], system: "", tools: []) { if case .text = $0 { sawPartial = true } } }
    for _ in 0..<100 where !sawPartial { try await Task.sleep(for: .milliseconds(2)) }
    task.cancel()
    do { _ = try await task.value; throw FAError("取消不得返回完整答案") }
    catch { try t.expect(sawPartial && (error is CancellationError || (error as? URLError)?.code == .cancelled), "流式输出期间取消") }
}
