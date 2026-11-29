import Foundation
import FrontierCore
import FrontierCodex

@MainActor func main() async throws {
    if CommandLine.arguments.contains("--integration") { try await integration(); return }
    if CommandLine.arguments.contains("--version") { print(try await EmbeddedCodex.shared.version()); return }
    let t = Checks()
    let tools = ToolCatalog.tools(mode: .research, scope: .web)
    let payload: JSONValue = ["content": "", "tool_calls": [["name": "web_search", "arguments_json": "{\"query\":\"source\"}"]]]
    let reply = try CodexCodec.reply(payload.json(), tools: tools)
    try t.expect(reply.calls.count == 1 && reply.text.isEmpty && reply.calls[0].name == "web_search", "CLI actions use FA tools")
    try t.expect(reply.message["tool_calls"].array[0]["id"].string.hasPrefix("call_"), "FA call identifiers")
    try t.rejects("null content") { _ = try CodexCodec.reply("{\"content\":null,\"tool_calls\":[]}",tools:tools) }
    try t.rejects("unknown tool") { _ = try CodexCodec.reply("{\"content\":\"\",\"tool_calls\":[{\"name\":\"shell\",\"arguments_json\":\"{}\"}]}", tools:tools) }
    try t.rejects("array arguments") { _ = try CodexCodec.reply("{\"content\":\"\",\"tool_calls\":[{\"name\":\"web_search\",\"arguments_json\":\"[]\"}]}", tools:tools) }
    let e: JSONValue = ["type":"item.completed","item":["type":"agent_message","text":.string(try payload.json())]]
    let events = try e.json() + "\n{\"type\":\"turn.completed\"}\n"
    try t.expect(CodexCodec.finalMessage(events: events) == payload.json(), "only completed agent messages accepted")
    try t.rejects("missing completion") { _ = try CodexCodec.finalMessage(events: e.json()) }
    try t.rejects("failed turn") { _ = try CodexCodec.finalMessage(events: events + "{\"type\":\"turn.failed\"}\n") }
    try t.rejects("unexpected CLI tool use") { _ = try CodexCodec.finalMessage(events: events + "{\"type\":\"item.completed\",\"item\":{\"type\":\"command_execution\"}}\n") }
    let prompt = try JSONValue(data: CodexCodec.prompt(history: [["role":"assistant","content": "hi", "reasoning_content":"PRIVATE", "_response_items":["opaque"]]], system: "rules", tools:tools))
    try t.expect(prompt["conversation"].array[0]["content"] == "rules", "research rules remain in ordered conversation")
    try t.expect(!prompt.json().contains("PRIVATE") && !prompt.json().contains("opaque"), "provider-only reasoning removed")
    var settings = ConnectionSettings(); settings.transport = .codexCLI; settings.model = "third-party\"model\n"
    let config = try CodexCodec.configuration(settings:settings,relay:URL(string:"http://127.0.0.1:1234/v1")!)
    try t.expect(config.contains("shell_tool = false") && config.contains("responses_websockets = false"), "CLI tools and websockets disabled")
    try t.expect(config.contains("env_key = \"FA_RELAY_TOKEN\""), "provider secret never passed to guest")
    try t.expect(CodexCodec.quoted("a\"\\\n") == "\"a\\\"\\\\\\u000A\"", "TOML input escaping")
    try t.rejects("nonlocal relay") { _ = try CodexCodec.configuration(settings:settings, relay:URL(string:"http://example.com:80/v1")!) }
    settings.effort = "xhigh"
    try t.expect(CodexCodec.configuration(settings: settings, relay: URL(string: "http://127.0.0.1:1234/v1")!).contains("model_reasoning_effort = \"xhigh\""), "CLI accepts extra-high reasoning")
    settings.effort = "unknown"
    try t.rejects("unknown reasoning effort") { _ = try CodexCodec.configuration(settings: settings, relay: URL(string: "http://127.0.0.1:1234/v1")!) }
    let body = Data("{\"stream\":true,\"input\":[]}".utf8)
    func request(_ extra:String = "", path: String = "/v1/responses", token: String = "token", length: Int? = nil) -> Data {
        Data("POST \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer \(token)\r\nUser-Agent: codex_cli_rs/0.130.0\r\nOriginator: codex_cli_rs\r\nsession_id: fixture-session\r\nthread_id: fixture-thread\r\nContent-Length: \(length ?? body.count)\r\n\(extra)\r\n".utf8) + body
    }
    let parsed = try RelayRequest.parse(request(), token:"token")!
    try t.expect(parsed.body == body, "Responses body preserved byte-for-byte")
    let upstream = try parsed.upstream(target:URL(string:"https://provider.example/custom/responses")!,key:"real-key")
    let normalized = try JSONValue(data:upstream.httpBody!)
    try t.expect(normalized["tools"] == [] && normalized["tool_choice"] == "none" && normalized["stream"] == true, "FA disables native CLI tools at provider boundary")
    try t.expect(upstream.value(forHTTPHeaderField:"Authorization") == "Bearer real-key", "native credential replaces relay token")
    try t.expect(upstream.value(forHTTPHeaderField:"User-Agent") == "codex_cli_rs/0.130.0", "authentic CLI user agent preserved")
    try t.expect(upstream.value(forHTTPHeaderField:"Originator") == "codex_cli_rs", "authentic originator preserved")
    try t.expect(upstream.value(forHTTPHeaderField:"session_id") == "fixture-session" && upstream.value(forHTTPHeaderField:"thread_id") == "fixture-thread", "CLI underscore headers preserved")
    try t.expect(upstream.value(forHTTPHeaderField:"Host") == nil, "local Host header not forwarded")
    try t.expect(try RelayRequest.parse(Data(request().dropLast()),token:"token") == nil, "fragmented request awaits full body")
    try t.rejects("wrong relay token") { _ = try RelayRequest.parse(request(token:"wrong"), token:"token") }
    try t.rejects("extra HTTP pipeline bytes") { _ = try RelayRequest.parse(request() + Data("GET /".utf8), token:"token") }
    try t.rejects("unknown path") { _ = try RelayRequest.parse(request(path:"/v1/models"), token:"token") }
    try t.rejects("chunked ambiguity") { _ = try RelayRequest.parse(request("Transfer-Encoding: chunked\r\n"), token:"token") }
    try t.rejects("duplicate auth") { _ = try RelayRequest.parse(request("Authorization: Bearer token\r\n"), token:"token") }
    try t.rejects("compressed body") { _ = try RelayRequest.parse(request("Content-Encoding: gzip\r\n"), token:"token") }
    try t.rejects("oversized body") { _ = try RelayRequest.parse(request(length:2_000_000), token:"token") }
    // Actual loopback listener: valid token reaches upstream, invalid token is closed.
    let relay = try LoopbackRelay(settings: ConnectionSettings(), key: "test-not-a-provider-key")
    let address = try await relay.start()
    try t.expect(address.host == "127.0.0.1" && address.port != nil, "listener binds loopback ephemeral port")
    var badRequest = URLRequest(url:address.appendingPathComponent("responses")); badRequest.httpMethod = "POST"; badRequest.httpBody = body
    badRequest.setValue("Bearer invalid", forHTTPHeaderField:"Authorization")
    let network = URLSession(configuration:.ephemeral)
    do { _ = try await network.data(for:badRequest); throw FAError("invalid relay token unexpectedly accepted") }
    catch let error as FAError { throw error } catch { t.count += 1 }
    relay.stop(); network.invalidateAndCancel()
    try await relayFailureChecks(t)
    print("PASS: \(t.count) Codex adapter/relay checks; runtime: \(EmbeddedCodex.status)")
}
do { try await main() } catch { print("FAIL: \(error)"); exit(1) }
