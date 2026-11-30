import Foundation

/// Credentials live in Keychain, never in this configuration or research history.
public struct SearchSettings: Codable, Equatable, Sendable {
    public enum Engine: String, Codable, CaseIterable, Sendable {
        case automatic, google, bing, combined
        public var title: String { switch self { case .automatic: "服务默认"; case .google: "Google"; case .bing: "Bing"; case .combined: "Google + Bing" } }
        var path: String { switch self { case .automatic: "search"; case .google: "google/search"; case .bing: "bing/search"; case .combined: "mega/search" } }
    }
    public var enabled = false
    public var endpoint = "https://fathomsearch.xyz"
    public var engine = Engine.automatic
    public var browserFallback = true
    public var extractFallback = true
    public init() {}
    public func baseURL() throws -> URL {
        let value = endpoint.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let url = try Endpoint.web(value)
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.query == nil, parts.fragment == nil,
              !["/docs", "/search", "/extract", "/mcp", "/me"].contains(where: { parts.path.hasSuffix($0) }) else {
            throw FAError("搜索接口请填写根地址，例如 https://fathomsearch.xyz，不要包含 /docs、/search、/mcp 或查询参数")
        }
        return url
    }
    public func url(path: String, parameters: [URLQueryItem]) throws -> URL {
        var parts = URLComponents(url: try baseURL().appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        parts.queryItems = parameters
        // The server decodes form-style query values, where an unescaped '+' means a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw FAError("Fathom 请求地址格式不正确") }
        return url
    }
}

public struct SearchAPIError: Error, LocalizedError, Sendable {
    public let status: Int
    public var message: String {
        let reason: String
        switch status {
        case 400: reason = "搜索参数无效，请检查查询或引擎设置"
        case 401: reason = "搜索 API Key 无效，请在“联网搜索”中检查密钥"
        case 403: reason = "请求被服务拒绝，请检查 Key 权限或联系 Fathom 排查访问限制"
        case 429: reason = "搜索接口限流、配额或余额不足，请检查 Fathom 控制台后重试"
        case 502: reason = "上游搜索引擎或页面解析失败，可换引擎或来源"
        case 503: reason = "搜索服务暂不可用"
        case 504: reason = "服务端等待搜索或正文提取超时，可换搜索引擎或稍后重试"
        case 300..<400: reason = "搜索接口要求跳转，请填写最终 HTTPS 根地址"
        default: reason = "搜索服务请求失败，请检查接口地址或稍后重试"
        }
        return "Fathom：\(reason)（HTTP \(status)）"
    }
    public var errorDescription: String? { message }
    public var blocksFurtherRequests: Bool { [401, 403, 429].contains(status) }
}

/// Uses REST so both direct model calls and the embedded Codex use FA's evidence pipeline.
@MainActor public final class FathomSearchClient {
    public let settings: SearchSettings
    private let key: String
    private let configuration: URLSessionConfiguration
    private var blocked: SearchAPIError?
    public init(settings: SearchSettings, key: String, configuration: URLSessionConfiguration = .ephemeral) {
        self.settings = settings; self.key = key; self.configuration = configuration
    }
    private func get(path: String, parameters: [URLQueryItem]) async throws -> JSONValue {
        try Task.checkCancellation()
        if let blocked { throw blocked }
        var request = try ProviderHTTP.request(url: settings.url(path: path, parameters: parameters), key: key)
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        request.setValue(key.trimmed, forHTTPHeaderField: "X-API-KEY")
        do {
            let bytes = try await ProviderHTTP.data(request, limit: 2_097_152, timeout: 60, configuration: configuration, operation: "Fathom 搜索", errorForStatus: { SearchAPIError(status: $0) })
            guard let json = try? JSONValue(data: bytes), case .object = json else { throw FAError("Fathom 返回的不是有效 JSON，请检查搜索接口地址") }
            guard json["error"] == .null || json["error"] == .string("") || json["error"] == .bool(false), json["success"] != .bool(false) else {
                throw FAError("Fathom 返回服务错误，未获得可用结果；请在设置中手动测试搜索或检查服务状态")
            }
            return json
        } catch let error as SearchAPIError {
            if error.blocksFurtherRequests { blocked = error }
            throw error
        }
    }
    public func search(_ query: String) async throws -> JSONValue {
        try await search(query, minimal: false)
    }
    public func testSearch() async throws -> Int {
        try await search("golang", minimal: true)["results"].array.count
    }
    private func search(_ query: String, minimal: Bool) async throws -> JSONValue {
        let query = query.trimmed
        guard !query.isEmpty, query.count <= 500 else { throw FAError("搜索词需为 1–500 字符") }
        var parameters = [URLQueryItem(name: "text", value: query)]
        if !minimal { parameters += [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "limit", value: "8")] }
        if settings.engine == .combined { parameters.append(URLQueryItem(name: "engines", value: "bing,google")) }
        return try Self.searchResult(await get(path: settings.engine.path, parameters: parameters), query: query)
    }
    public func extract(_ url: String) async throws -> JSONValue {
        let target = try Endpoint.web(url).absoluteString
        return try Self.extractedPage(await get(path: "extract", parameters: [URLQueryItem(name: "url", value: target), URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "cache", value: "use")]), requested: target)
    }
    public static func searchResult(_ json: JSONValue, query: String) throws -> JSONValue {
        let items: [JSONValue]
        if case .array(let rows) = json["results"] { items = rows }
        else if case .array(let rows) = json["data"]["results"] { items = rows }
        else { throw FAError("Fathom 搜索返回格式不兼容：缺少 results 列表") }
        var seen = Set<String>(); var results: [JSONValue] = []
        for item in items {
            guard let url = try? Endpoint.web(item["url"].string), seen.insert(Endpoint.canonical(url.absoluteString)).inserted else { continue }
            let snippet = item["snippet"].string.isEmpty ? item["description"].string : item["snippet"].string
            results.append(["url": .string(url.absoluteString), "title": .string(String(item["title"].string.prefix(240))), "snippet": .string(String(snippet.prefix(700)))])
            if results.count == 8 { break }
        }
        guard !results.isEmpty else { throw FAError("Fathom 未返回可读取的 HTTPS 结果；这不代表相关事实不存在，可换查询或引擎") }
        return ["query": .string(query), "provider": "Fathom", "results": .array(results), "fallback": false, "hint": "搜索片段只用于定位，不是正文证据，请 web_open 打开原始来源"]
    }
    public static func extractedPage(_ json: JSONValue, requested: String) throws -> JSONValue {
        _ = try Endpoint.web(requested)
        let payload = json["data"].object.isEmpty ? json : json["data"]
        let content = payload["content"].string.isEmpty ? payload["markdown"].string : payload["content"].string
        let title = payload["title"].string
        guard content.trimmed.count >= 40 else { throw FAError("Fathom 没有返回可用正文（content/markdown），不能将摘要或空响应计作证据") }
        let opening = title + "\n" + String(content.prefix(400))
        guard opening.range(of: #"(?im)^\s*[#>*\s]*(just a moment|access denied|verify (you are|that you are) human|checking your browser|验证您的身份|请完成安全验证)"#, options: .regularExpression) == nil,
              !content.trimmed.lowercased().hasPrefix("<!doctype html"), !content.trimmed.lowercased().hasPrefix("<html") else {
            throw FAError("Fathom 返回验证页或 HTML，未取得正文，请换用公开可读来源")
        }
        let rawURL = !payload["final_url"].string.isEmpty ? payload["final_url"].string : payload["url"].string
        let final = try Endpoint.web(rawURL.isEmpty ? requested : rawURL)
        return ["url": .string(final.absoluteString), "requested_url": .string(requested), "title": .string(String(title.prefix(300))), "text": .string(String(content.prefix(500_000))), "provider": "Fathom Extract", "truncated": .bool(content.count > 500_000)]
    }
}
