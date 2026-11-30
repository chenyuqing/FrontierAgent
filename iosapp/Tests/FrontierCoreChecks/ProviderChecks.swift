import Foundation
import ImageIO
import CoreGraphics
import FrontierCore

final class ProviderFixtureState: @unchecked Sendable {
    private let lock = NSLock()
    private var status = 200
    private var body = Data()
    private var download = Data()
    private var pending = false
    private var seen: [URLRequest] = []
    func set(status: Int = 200, body: Data, download: Data = Data(), pending: Bool = false) {
        lock.lock(); defer { lock.unlock() }; self.status = status; self.body = body; self.download = download; self.pending = pending; seen = []
    }
    func take(_ request: URLRequest) -> (Int, Data, Bool) {
        lock.lock(); defer { lock.unlock() }; seen.append(request)
        return request.url?.host == "image-cdn.invalid" ? (200, download, false) : (status, body, pending)
    }
    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return seen }
}
final class ProviderFixture: URLProtocol, @unchecked Sendable {
    static let state = ProviderFixtureState()
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".invalid") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, body, pending) = Self.state.take(request)
        if pending { return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
func fixturePNG() throws -> Data {
    let context = CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 0.5, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
    let data = NSMutableData(); let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { throw FAError("fixture PNG failed") }; return data as Data
}
struct FixedImageGenerator: ImageGenerating {
    var data: Data
    func generate(prompt: String) async throws -> GeneratedImage { try GeneratedImage(data: data) }
}
struct FailedImageGenerator: ImageGenerating {
    func generate(prompt: String) async throws -> GeneratedImage { throw FAError("生图 fixture 失败") }
}
@MainActor func providerChecks(_ t: Checks, store: SessionStore) async throws {
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ProviderFixture.self]
    let payload = try JSONValue.object(["data": [["id": "image-b"], ["id": "chat-a"], ["id": "image-b"], ["id": .null], ["id": ""]]]).data()
    let endpoints = ["https://provider.invalid/v1/", "https://provider.invalid/v1/chat/completions", "https://provider.invalid/v1/responses", "https://provider.invalid/v1/images/generations", "https://provider.invalid/v1/models"]
    for endpoint in endpoints {
        ProviderFixture.state.set(body: payload)
        let ids = try await ModelDiscovery.fetch(endpoint: endpoint, key: "fixture-secret", configuration: config)
        try t.expect(ids == ["chat-a", "image-b"], "真实网络客户端解析并去重模型列表")
        let request = ProviderFixture.state.requests[0]
        try t.expect(request.httpMethod == "GET" && request.url?.absoluteString == "https://provider.invalid/v1/models", "完整路径转为 models")
        try t.expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-secret", "目录使用该组密钥")
    }
    try t.expect(Endpoint.resource("https://provider.invalid/proxy/v2", path: "models").path == "/proxy/v2/models", "保留第三方自定义路径")
    var searchSettings = SearchSettings()
    try t.expect(try searchSettings.baseURL().host == "fathomsearch.xyz", "Fathom 默认 HTTPS 根地址")
    for invalid in ["http://search.example", "https://user:password@search.example", "https://search.example?key=x", "https://127.0.0.1"] {
        searchSettings.endpoint = invalid
        try t.rejects("搜索接口地址拒绝凭据、明文或本机地址") { _ = try searchSettings.baseURL() }
    }
    searchSettings.endpoint = "https://search.invalid"
    searchSettings.engine = .combined
    let searchPayload = try JSONValue.object(["results": [
        ["title": "Source", "url": "https://one.example/article", "snippet": "A search hint"],
        ["title": "duplicate", "url": "https://one.example/article#section", "snippet": "duplicate"],
        ["title": "local", "url": "https://127.0.0.1/private", "snippet": "private"]
    ]]).data()
    for (engine, path, query) in [(SearchSettings.Engine.automatic, "/search", "text=golang"), (.google, "/google/search", "text=golang"), (.bing, "/bing/search", "text=golang"), (.combined, "/mega/search", "text=golang&engines=bing,google")] {
        searchSettings.engine = engine
        ProviderFixture.state.set(body: searchPayload)
        let count = try await FathomSearchClient(settings: searchSettings, key: "fixture-probe", configuration: config).testSearch()
        let request = ProviderFixture.state.requests[0]
        try t.expect(count == 1 && request.url?.path == path && request.url?.query == query, "Fathom 测试使用文档最小请求和所选引擎路径")
    }
    searchSettings.engine = .combined
    ProviderFixture.state.set(body: searchPayload)
    let searchClient = FathomSearchClient(settings: searchSettings, key: "ft-test-fixture", configuration: config)
    let searchResult = try await searchClient.search("primary evidence")
    try t.expect(searchResult["results"].array.count == 1 && searchResult["provider"] == "Fathom", "搜索结果过滤不安全来源并去重")
    let searchRequest = ProviderFixture.state.requests[0]
    try t.expect(searchRequest.url?.path == "/mega/search" && searchRequest.value(forHTTPHeaderField: "X-API-KEY") == "ft-test-fixture" && searchRequest.value(forHTTPHeaderField: "Authorization") == nil, "多引擎 API 使用专用 Key Header")
    _ = try await searchClient.search("C++ & Swift")
    try t.expect(ProviderFixture.state.requests.last?.url?.absoluteString.contains("text=C%2B%2B%20%26%20Swift") == true, "保留查询中的加号、空格和分隔符")
    ProviderFixture.state.set(body: try JSONValue.object(["data": ["title": "Primary source", "content": .string(String(repeating: "Verified original source content. ", count: 8)), "url": "https://one.example/final"]]).data())
    let extracted = try await searchClient.extract("https://one.example/article")
    try t.expect(extracted["url"] == "https://one.example/final" && extracted["text"].string.count > 40, "Extract 正文返回可作来源读取的内容")
    try t.expect(ProviderFixture.state.requests.last?.url?.path == "/extract" && ProviderFixture.state.requests.last?.value(forHTTPHeaderField: "X-API-KEY") == "ft-test-fixture", "Extract 走 Fathom 并使用专用 Key Header")
    for body in [
        try JSONValue.object(["error": "temporarily unavailable"]).data(),
        try JSONValue.object(["content": .string("Access denied. " + String(repeating: "blocked ", count: 10))]).data()
    ] {
        ProviderFixture.state.set(body: body)
        do { _ = try await searchClient.extract("https://one.example/a"); throw CancellationError() }
        catch is FAError { t.count += 1 }
    }
    ProviderFixture.state.set(status: 401, body: Data("private API response".utf8))
    do { _ = try await FathomSearchClient(settings: searchSettings, key: "ft-test-fixture", configuration: config).search("query"); throw FAError("Fathom 应识别认证失败") }
    catch let error as SearchAPIError { try t.expect(error.status == 401 && !safeError(error).contains("private"), "Fathom 错误不泄露上游响应内容") }
    ProviderFixture.state.set(status: 504, body: Data("upstream timeout".utf8))
    do { _ = try await searchClient.testSearch(); throw FAError("Fathom 应识别服务端超时") }
    catch let error as SearchAPIError { try t.expect(error.status == 504 && !error.blocksFurtherRequests, "Fathom 504 可以稍后手动重试") }
    for invalid in ["null", "{}", "{\"data\":[]}", "<html>login</html>", "{\"data\":[{\"id\":null}]}"] { try t.rejects("空或不兼容列表明确失败") { _ = try ModelDiscovery.decode(Data(invalid.utf8)) } }
    try t.expect(ModelDiscovery.decode(Data("[\"z\",\"a\"]".utf8)) == ["a", "z"], "兼容字符串数组目录")
    for code in [401, 403, 404, 405, 429, 500, 302] {
        ProviderFixture.state.set(status: code, body: Data("PRIVATE fixture-secret".utf8))
        do { _ = try await ModelDiscovery.fetch(endpoint: endpoints[0], key: "fixture-secret", configuration: config); throw CancellationError() }
        catch let error as FAError { try t.expect(!safeError(error).contains("PRIVATE") && !safeError(error).contains("fixture-secret") && !safeError(error).contains("null"), "目录 HTTP 错误无敏感原文") }
    }
    ProviderFixture.state.set(body: payload, pending: true)
    let job = Task { try await ModelDiscovery.fetch(endpoint: endpoints[0], key: "fixture-secret", configuration: config) }
    try await Task.sleep(for: .milliseconds(80)); job.cancel()
    do { _ = try await job.value; throw FAError("目录取消未生效") } catch is CancellationError { t.count += 1 } catch let e as URLError where e.code == .cancelled { t.count += 1 }
    var group = ModelGroup(name: "画图", kind: .image); group.connection.endpoint = "https://provider.invalid/custom/v1"; group.connection.model = "image-b"
    let png = try fixturePNG()
    ProviderFixture.state.set(body: try JSONValue.object(["data": [["b64_json": .string(png.base64EncodedString())]]]).data())
    let image = try await ImageGenerationClient(group: group, key: "image-key", configuration: config).generate(prompt: "一棵树")
    try t.expect(image.width == 32 && image.height == 24 && image.data == png, "生图 Base64 解析与图片校验")
    let imageRequest = ProviderFixture.state.requests[0]
    try t.expect(imageRequest.url?.path == "/custom/v1/images/generations" && imageRequest.httpMethod == "POST", "请求独立生图地址")
    try t.expect(imageRequest.value(forHTTPHeaderField: "Authorization") == "Bearer image-key", "生图使用独立密钥")
    // URLSession may expose body as an input stream to URLProtocol.
    let body: Data
    if let data = imageRequest.httpBody { body = data } else {
        let stream = imageRequest.httpBodyStream!; stream.open(); defer { stream.close() }; var data = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable { let count = stream.read(&buffer, maxLength: buffer.count); if count <= 0 { break }; data.append(contentsOf: buffer.prefix(count)) }; body = data
    }
    let encoded = try JSONValue(data: body)
    try t.expect(encoded["model"] == "image-b" && encoded["prompt"] == "一棵树" && encoded["n"] == 1 && encoded["response_format"] == .null, "生图最小参数及模型隔离")
    ProviderFixture.state.set(body: try JSONValue.object(["data": [["url": "https://image-cdn.invalid/image.png?signature=fixture"]]]).data(), download: png)
    _ = try await ImageGenerationClient(group: group, key: "image-key", configuration: config).generate(prompt: "树")
    try t.expect(ProviderFixture.state.requests.count == 2 && ProviderFixture.state.requests.last?.value(forHTTPHeaderField: "Authorization") == nil, "CDN 下载不携带 API Key")
    for response in ["null", "{\"data\":[]}", "{\"data\":[{\"b64_json\":\"broken\"}]}", "{\"data\":[{\"url\":\"http://image-cdn.invalid/a\"}]}"] {
        ProviderFixture.state.set(body: Data(response.utf8))
        do { _ = try await ImageGenerationClient(group: group, key: "image-key", configuration: config).generate(prompt: "树"); throw CancellationError() }
        catch is FAError { t.count += 1 }
    }
    try t.rejects("伪造图片拒绝保存") { _ = try GeneratedImage(data: Data("not an image".utf8)) }
    let ws = try store.workspace(UUID()); let path = try ws.saveImage(image)
    try t.expect(Data(contentsOf: ws.resolve(path)) == png && ws.list().contains { $0.path == path && $0.isImage }, "生图文件可持久化和列出")
    var session = ResearchSession(); session.mode = .chat
    let script = try ScriptedModel([response("generate_image", ["prompt": "画一棵树"]), ModelReply(text: "图片已生成。")])
    let engine = try AgentEngine(session: session, store: store, model: script, web: FixtureWeb(), images: FixedImageGenerator(data: png))
    await engine.run("帮我画一棵树")
    let saved = try store.load(session.id)
    try t.expect(saved.messages.contains { $0.role == "image" && $0.imagePath?.hasSuffix(".png") == true } && saved.messages.last?.text == "图片已生成。", "对话工具实际生成图片并恢复图片消息")
    try t.expect(!saved.history.description.contains(png.base64EncodedString()), "图片二进制不进入模型历史")
    try t.expect(ToolCatalog.tools(mode: .chat, scope: .documents).contains { $0["function"]["name"] == "generate_image" }, "生图入口始终可检测配置，不把缺配置当作没有能力")
    for unavailable in [ImageModelAvailability.notConfigured, .disabled, .missingKey] {
        var absent = ResearchSession(); absent.mode = .chat
        let probe = try ScriptedModel([response("generate_image", ["prompt": "画树"]), ModelReply(text: unavailable.message)])
        let checked = try AgentEngine(session: absent, store: store, model: probe, web: FixtureWeb(), imageAvailability: unavailable)
        await checked.run("帮我画一棵树")
        try t.expect(checked.session.messages.contains { $0.role == "tool" && $0.success == false && $0.detail?.contains(unavailable.message) == true } && !checked.session.messages.contains { $0.role == "image" }, "缺配置、未启用、缺密钥分别返回真实状态")
        try t.expect(probe.systems.allSatisfy { $0.contains(unavailable.message) }, "每轮向对话模型传递真实生图状态")
    }
    var recoverySession = ResearchSession(); recoverySession.mode = .chat
    let recoveryModel = try ScriptedModel([ModelReply(text: "抱歉，我不能进行生图，但可以提供提示词。"), response("generate_image", ["prompt": "清晨森林的书籍封面"]), ModelReply(text: "封面已生成。")])
    let recovery = try AgentEngine(session: recoverySession, store: store, model: recoveryModel, web: FixtureWeb(), images: FixedImageGenerator(data: png))
    await recovery.run("为这本森林童话设计一张封面")
    try t.expect(recovery.session.messages.contains { $0.role == "image" } && !recovery.session.messages.contains { $0.text.contains("我不能进行生图") }, "错误能力拒绝先纠正再实际生成图片，不展示错误拒绝")
    var stubbornSession = ResearchSession(); stubbornSession.mode = .chat
    let stubbornModel = ScriptedModel([ModelReply(text: "我无法生成图片。"), ModelReply(text: "我无法生成图片。")])
    let stubborn = try AgentEngine(session: stubbornSession, store: store, model: stubbornModel, web: FixtureWeb(), images: FixedImageGenerator(data: png))
    await stubborn.run("画一棵树")
    try t.expect(stubbornModel.histories.count == 2 && stubborn.session.messages.last?.text.contains("当前对话模型没有调用生图工具") == true && !stubborn.session.messages.contains { $0.role == "image" }, "最多纠正一次，仍不调用时明确报告调度失败")
    var noImageSession = ResearchSession(); noImageSession.mode = .chat
    let noImageModel = ScriptedModel([ModelReply(text: "我不能进行生图。")])
    let noImage = try AgentEngine(session: noImageSession, store: store, model: noImageModel, web: FixtureWeb())
    await noImage.run("帮我画树")
    try t.expect(noImage.session.messages.last?.text == ImageModelAvailability.notConfigured.message && noImageModel.histories.count == 1, "未配置时直接显示设置提示，不额外调用模型")
    var quoteSession = ResearchSession(); quoteSession.mode = .chat
    let quote = "“我不能进行生图”是旧版能力说明。"
    let quoteModel = ScriptedModel([ModelReply(text: quote)])
    let quoteEngine = try AgentEngine(session: quoteSession, store: store, model: quoteModel, web: FixtureWeb(), images: FixedImageGenerator(data: png))
    await quoteEngine.run("解释这句旧说明")
    try t.expect(quoteEngine.session.messages.last?.text == quote && quoteModel.histories.count == 1, "引用或解释能力说明不触发纠正或生图")
    var failedSession = ResearchSession(); failedSession.mode = .chat
    let failedModel = try ScriptedModel([response("generate_image", ["prompt": "画树"]), response("generate_image", ["prompt": "画树"]), ModelReply(text: "生图接口调用失败，请检查接口设置。")])
    let failed = try AgentEngine(session: failedSession, store: store, model: failedModel, web: FixtureWeb(), images: FailedImageGenerator())
    await failed.run("画树")
    try t.expect(!failed.session.messages.contains { $0.role == "image" } && failed.session.messages.contains { $0.detail?.contains("相同画图描述") == true }, "失败不显示假图且阻止重复计费请求")
    let portable = ModelCodec.portableHistory([["role": "assistant", "content": "", "reasoning_content": "provider-only", "_response_items": [["id": "secret-id"]], "tool_calls": [["id": "call", "type": "function", "function": ["name": "list_files", "arguments": "{}"]]]], ["role": "tool", "tool_call_id": "call", "content": "[]"]])
    try t.expect(portable[0]["_response_items"] == .null && portable[0]["reasoning_content"] == .null && portable[1]["tool_call_id"] == portable[0]["tool_calls"].array[0]["id"], "换模型保留工具对话且剔除服务商专有上下文")
}
