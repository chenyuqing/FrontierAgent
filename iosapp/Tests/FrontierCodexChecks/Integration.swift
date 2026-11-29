import Foundation
import FrontierCore
import FrontierCodex
import CoreGraphics
import ImageIO

final class FixtureState: @unchecked Sendable {
    let lock = NSLock()
    var replies: [JSONValue] = []
    var requests: [URLRequest] = []
    var bodies: [JSONValue] = []
    func set(_ replies: [JSONValue]) { lock.lock(); defer { lock.unlock() }; self.replies = replies; requests = []; bodies = [] }
    func next(_ request: URLRequest) throws -> JSONValue {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating:0,count:8192)
            while stream.hasBytesAvailable { let n = stream.read(&buffer,maxLength:buffer.count); if n <= 0 { break }; data.append(contentsOf:buffer.prefix(n)) }
        }
        bodies.append((try? JSONValue(data:data)) ?? .null)
        guard !replies.isEmpty else { throw FAError("fixture exhausted") }; return replies.removeFirst()
    }
}
final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    static let state = FixtureState()
    override class func canInit(with request:URLRequest) -> Bool { request.url?.host == "fa-fixture.invalid" }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let answer = try Self.state.next(request).json()
            let message: JSONValue = ["id":"msg_fixture", "type":"message", "role":"assistant", "status":"completed", "content":[["type":"output_text", "text":.string(answer),"annotations":[]]]]
            let events: [JSONValue] = [
                ["type":"response.created", "response":["id":"resp_fixture","object":"response","status":"in_progress","output":[]]],
                ["type":"response.output_item.added", "output_index":0,"item":["id":"msg_fixture","type":"message","role":"assistant","status":"in_progress","content":[]]],
                ["type":"response.content_part.added", "item_id":"msg_fixture", "output_index":0,"content_index":0,"part":["type":"output_text","text":"","annotations":[]]],
                ["type":"response.output_text.delta", "item_id":"msg_fixture", "output_index":0,"content_index":0,"delta":.string(answer)],
                ["type":"response.output_text.done", "item_id":"msg_fixture", "output_index":0,"content_index":0,"text":.string(answer)],
                ["type":"response.content_part.done", "item_id":"msg_fixture", "output_index":0,"content_index":0,"part":message["content"].array[0]],
                ["type":"response.output_item.done", "output_index":0,"item":message],
                ["type":"response.completed","response":["id":"resp_fixture","object":"response","status":"completed","output":[message],"usage":["input_tokens":100,"output_tokens":30,"total_tokens":130,"input_tokens_details":["cached_tokens":0],"output_tokens_details":["reasoning_tokens":0]]]]
            ]
            let stream = try events.enumerated().map { index,value -> String in
                var event = value; event["sequence_number"] = .number(Double(index))
                return "event: \(event["type"].string)\ndata: \(try event.json())\n\n"
            }.joined()
            client?.urlProtocol(self, didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"text/event-stream"])!, cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data(stream.utf8)); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self,didFailWithError:error) }
    }
    override func stopLoading() {}
}
@MainActor final class NoWeb: WebReading {
    func search(_ query:String) async throws -> JSONValue { throw FAError("unexpected web request") }
    func open(_ url:String, offset:Int) async throws -> JSONValue { throw FAError("unexpected web request") }
    func cancel() {}
}
@MainActor func integration() async throws {
    guard EmbeddedCodex.available else { throw FAError("Prepare runtime before --integration") }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FA-real-cli-test-"+UUID().uuidString)
    // The guest kernel remains mounted for process lifetime; cleanup occurs after all calls.
    defer { try? FileManager.default.removeItem(at:root) }
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses=[FixtureProtocol.self, RelayFaultProtocol.self]
    let runtime = EmbeddedCodex(base:root.appendingPathComponent("runtime"),relayConfiguration:config)
    if CommandLine.arguments.contains("--diagnostic") { runtime.diagnostic = { output, errors in print("CLI stdout:", output); print("CLI stderr:", errors) } }
    print("Actual guest:",try await runtime.version())
    if CommandLine.arguments.contains("--images") { try await imageIntegration(runtime: runtime, root: root); return }
    let quote = "This original document provides a continuous verified passage for the research evidence check."
    func action(_ name:String,_ args:JSONValue) throws -> JSONValue { ["content":"","tool_calls":[["name":.string(name),"arguments_json":.string(try args.json())]]] }
    FixtureProtocol.state.set(try [
        action("research_plan",["questions":["What does the source support?"]]),
        action("read_file",["path":"inputs/source.txt"]),
        action("record_evidence",["question_id":"Q1","source_id":"S1","finding":"The source supports the stated evidence.","quote":.string(quote)]),
        action("review_research",["status":"ready","assessment":"An exact quote supports the document question.","limitations":"Only the imported document was checked."]),
        action("finalize_answer",["content":"# Verified report\n\nThe original document supports the finding [S1]."])
    ])
    var settings = ConnectionSettings();settings.transport = .codexCLI;settings.endpoint="https://fa-fixture.invalid/v1";settings.model="gpt-5.1-codex-mini"
    let store = try SessionStore(root:root.appendingPathComponent("sessions"))
    var session = ResearchSession(); session.scope = .documents
    _ = try store.workspace(session.id).importText(name:"source.txt",data:Data(quote.utf8))
    let client = CodexCliClient(settings:settings,key:"fixture-key-not-real",runtime:runtime)
    let engine = try AgentEngine(session:session,store:store,model:client,web:NoWeb()) { current in
        print("FA:", current.status, "steps",current.messages.filter{$0.role=="tool"}.count)
    }
    await engine.run("Research the imported source and produce a cited report.")
    guard engine.session.notebook?.done == true else { throw FAError("Real CLI research failed: "+engine.session.status+" "+(engine.session.messages.last?.text ?? "")) }
    guard engine.session.messages.filter({$0.role=="tool"}).count==5,
          engine.session.messages.last?.role=="report", FixtureProtocol.state.requests.count==5,
          FixtureProtocol.state.bodies.allSatisfy({ $0["stream"] == true && $0["tools"].array.isEmpty }),
          FixtureProtocol.state.requests.allSatisfy({ $0.value(forHTTPHeaderField:"Authorization")=="Bearer fixture-key-not-real" }) else { throw FAError("CLI integration invariants failed") }
    print("PASS: unmodified Linux Codex → native loopback relay → fixture Responses SSE → 5 FA research actions → persisted cited report. No paid provider used.")
    try await runtimeRecoveryChecks(runtime: runtime, settings: settings, root: root)
    try await webIntegration(runtime: runtime, settings: settings, root: root)
}

private struct IntegrationImageGenerator: ImageGenerating {
    func generate(prompt: String) async throws -> GeneratedImage {
        let context = CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0.5, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let bytes = NSMutableData(); let output = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(output) else { throw FAError("image fixture creation failed") }
        return try GeneratedImage(data: bytes as Data)
    }
}
@MainActor private func imageIntegration(runtime: EmbeddedCodex, root: URL) async throws {
    var settings = ConnectionSettings(); settings.transport = .codexCLI; settings.endpoint = "https://fa-fixture.invalid/v1"; settings.model = "gpt-5.4"; settings.effort = "xhigh"
    let client = CodexCliClient(settings: settings, key: "fixture-key-not-real", runtime: runtime)
    let store = try SessionStore(root: root.appendingPathComponent("image-sessions"))
    let action: JSONValue = ["content": "", "tool_calls": [["name": "generate_image", "arguments_json": "{\"prompt\":\"森林童话封面，温暖的手绘风格\"}"]]]
    FixtureProtocol.state.set([
        ["content": "我不能进行生图。", "tool_calls": []], action,
        ["content": "封面已生成。", "tool_calls": []]
    ])
    var session = ResearchSession(); session.mode = .chat
    let engine = try AgentEngine(session: session, store: store, model: client, web: NoWeb(), images: IntegrationImageGenerator())
    await engine.run("给森林童话设计一张封面")
    guard let image = engine.session.messages.first(where: { $0.role == "image" }), let path = image.imagePath,
          FileManager.default.fileExists(atPath: try store.workspace(session.id).resolve(path).path),
          engine.session.messages.last?.text == "封面已生成。",
          !engine.session.messages.contains(where: { $0.text == "我不能进行生图。" }),
          FixtureProtocol.state.bodies.count == 3,
          FixtureProtocol.state.bodies.allSatisfy({ $0["reasoning"]["effort"] == "xhigh" }) else {
        throw FAError("Real CLI image dispatch or xhigh failed: " + engine.session.status)
    }
    FixtureProtocol.state.set([action, ["content": .string(ImageModelAvailability.notConfigured.message), "tool_calls": []]])
    var missing = ResearchSession(); missing.mode = .chat
    let absent = try AgentEngine(session: missing, store: store, model: client, web: NoWeb())
    await absent.run("给森林童话设计一张封面")
    guard absent.session.messages.contains(where: { $0.role == "tool" && $0.success == false && $0.detail?.contains("你没有设置生图模型") == true }),
          absent.session.messages.last?.text == ImageModelAvailability.notConfigured.message,
          !absent.session.messages.contains(where: { $0.role == "image" }), FixtureProtocol.state.bodies.count == 2 else {
        throw FAError("Real CLI missing-image-model guidance failed")
    }
    print("PASS: real Linux Codex preserves xhigh, corrects a false capability denial, dispatches FA image generation and persists an actual PNG; missing configuration returns setup guidance. 5 model turns with fixtures only; no paid provider.")
}
