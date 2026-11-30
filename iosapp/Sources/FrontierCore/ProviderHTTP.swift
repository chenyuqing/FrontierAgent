import Foundation

private final class ProviderNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}

enum ProviderHTTP {
    static func request(url: URL, key: String) throws -> URLRequest {
        guard !key.trimmed.isEmpty, !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw FAError("请填写有效 API Key") }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + key.trimmed, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
    static func data(_ request: URLRequest, limit: Int, timeout: TimeInterval, configuration: URLSessionConfiguration, operation: String, errorForStatus: (@Sendable (Int) -> any Error)? = nil) async throws -> Data {
        try Task.checkCancellation()
        let config = configuration.copy() as! URLSessionConfiguration
        config.timeoutIntervalForRequest = timeout; config.timeoutIntervalForResource = timeout
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: ProviderNoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = request; request.timeoutInterval = timeout
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw FAError("\(operation)返回无效网络响应") }
        guard (200..<300).contains(http.statusCode) else {
            if let errorForStatus { throw errorForStatus(http.statusCode) }
            switch http.statusCode {
            case 401, 403: throw FAError("\(operation)认证失败（HTTP \(http.statusCode)），请检查这个模型组的 API Key 和权限")
            case 404, 405, 501: throw FAError("接口不支持\(operation)（HTTP \(http.statusCode)），请检查接口地址；模型列表不可用时仍可手动填写模型")
            case 429: throw FAError("\(operation)被限流或额度不足，请稍后重试")
            case 300..<400: throw FAError("\(operation)要求重定向，请填写最终 HTTPS 地址")
            default: throw FAError("\(operation)失败（HTTP \(http.statusCode)），请检查模型与参数或稍后重试")
            }
        }
        guard response.expectedContentLength <= limit else { throw FAError("\(operation)响应超过大小限制") }
        var data = Data(); data.reserveCapacity(min(limit, 65_536))
        for try await byte in bytes {
            if data.count % 4096 == 0 { try Task.checkCancellation() }
            guard data.count < limit else { throw FAError("\(operation)响应超过大小限制") }; data.append(byte)
        }
        try Task.checkCancellation(); return data
    }
}

public enum ModelDiscovery {
    public static func fetch(endpoint: String, key: String, configuration: URLSessionConfiguration = .ephemeral) async throws -> [String] {
        let request = try ProviderHTTP.request(url: Endpoint.resource(endpoint, path: "models"), key: key)
        let data = try await ProviderHTTP.data(request, limit: 2_097_152, timeout: 20, configuration: configuration, operation: "获取模型列表")
        return try decode(data)
    }
    public static func decode(_ data: Data) throws -> [String] {
        guard let json = try? JSONValue(data: data) else { throw FAError("模型列表不是有效 JSON，请检查接口地址；也可手动填写模型") }
        let items: [JSONValue]
        if case .array(let list) = json["data"] { items = list }
        else if case .array(let list) = json["models"] { items = list }
        else if case .array(let list) = json { items = list }
        else { throw FAError("接口返回的模型列表格式不兼容，仍可手动填写模型") }
        let ids = items.compactMap { item -> String? in
            let value = (item.string.isEmpty ? item["id"].string : item.string).trimmed
            return !value.isEmpty && value.count <= 200 && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) ? value : nil
        }
        let result = Array(Set(ids)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard !result.isEmpty else { throw FAError("接口没有返回可用模型，请检查权限，或手动填写模型") }
        return result
    }
}
