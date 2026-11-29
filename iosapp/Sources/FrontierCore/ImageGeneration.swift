import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageModelAvailability: Sendable, Equatable {
    case ready, notConfigured, disabled, missingKey
    public var message: String {
        switch self {
        case .ready: "已启用独立生图模型，可通过 generate_image 生成图片。"
        case .notConfigured: "你没有设置生图模型。请在“模型与设置”中添加并启用生图模型组。"
        case .disabled: "你已设置生图模型，但尚未启用。请在“模型与设置”中选择生图模型组并开启生图。"
        case .missingKey: "已选择生图模型，但缺少 API Key。请在“模型与设置”中补充该生图组的密钥。"
        }
    }
    static func isCapabilityDenial(_ text: String) -> Bool {
        var text = text.normalized.lowercased()
        for prefix in ["很抱歉，", "抱歉，", "对不起，", "sorry, "] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)) }
        let claims = ["我不能进行生图", "我无法进行生图", "我不能生成图片", "我无法生成图片", "我不能直接生成图片", "我无法直接生成图片", "无法直接为你生成图片", "我不具备生图能力", "我没有生图能力", "你没有设置生图模型", "当前未配置生图模型", "i cannot generate images", "i can't generate images", "i am unable to generate images", "i can't create images"]
        return claims.contains { claim in
            text == claim || ["。", "，", "；", ".", ",", ";", "但", " but"].contains { text.hasPrefix(claim + $0) }
        }
    }
}

public struct GeneratedImage: Sendable {
    public static let maxBytes = 20_971_520
    public let data: Data
    public let fileExtension: String
    public let width: Int
    public let height: Int
    public init(data: Data) throws {
        guard !data.isEmpty, data.count <= Self.maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetStatus(source) == .statusComplete,
              let type = CGImageSourceGetType(source) as String?,
              let ext = [UTType.png.identifier: "png", UTType.jpeg.identifier: "jpg", UTType.webP.identifier: "webp"][type],
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 8192, height <= 8192, width * height <= 40_000_000 else {
            throw FAError("接口未返回有效 PNG、JPEG 或 WebP 图片，或图片超过 20 MB / 4000 万像素")
        }
        self.data = data; self.fileExtension = ext; self.width = width; self.height = height
    }
}

public protocol ImageGenerating: Sendable {
    func generate(prompt: String) async throws -> GeneratedImage
}

public struct ImageGenerationClient: ImageGenerating {
    private let group: ModelGroup
    private let key: String
    private let configuration: URLSessionConfiguration
    public init(group: ModelGroup, key: String, configuration: URLSessionConfiguration = .ephemeral) {
        self.group = group; self.key = key; self.configuration = configuration
    }
    public func generate(prompt: String) async throws -> GeneratedImage {
        guard group.kind == .image else { throw FAError("请选择生图模型组") }; try group.validate()
        guard !prompt.trimmed.isEmpty, prompt.count <= 8000 else { throw FAError("画图描述需要 1–8000 个字符") }
        var request = try ProviderHTTP.request(url: Endpoint.resource(group.connection.endpoint, path: "images/generations"), key: key)
        request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: JSONValue = ["model": .string(group.connection.model.trimmed), "prompt": .string(prompt.trimmed), "n": 1]
        if !group.imageSize.isEmpty { body["size"] = .string(group.imageSize) }
        if !group.imageResponseFormat.isEmpty { body["response_format"] = .string(group.imageResponseFormat) }
        request.httpBody = try body.data()
        let data: Data
        do {
            data = try await ProviderHTTP.data(request, limit: 30_000_000, timeout: 180, configuration: configuration, operation: "生成图片")
        } catch let error as URLError where error.code == .timedOut {
            throw FAError("生图等待超时，服务端可能仍在处理。请检查服务商记录后重试")
        }
        guard let json = try? JSONValue(data: data), let item = json["data"].array.first else { throw FAError("生图接口未返回图片，请确认支持 Images Generations 协议") }
        if case .string(let base64) = item["b64_json"], !base64.isEmpty {
            guard let decoded = Data(base64Encoded: base64) else { throw FAError("生图接口返回的图片编码损坏") }
            return try GeneratedImage(data: decoded)
        }
        guard let components = URLComponents(string: item["url"].string), components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty, components.user == nil, components.password == nil,
              let url = components.url else { throw FAError("生图接口未返回图片数据或有效 HTTPS 下载地址") }
        // Signed CDN URLs may contain query parameters. Never forward the provider's API key.
        _ = try Endpoint.web(url.absoluteString)
        let image = try await ProviderHTTP.data(URLRequest(url: url), limit: GeneratedImage.maxBytes, timeout: 60, configuration: configuration, operation: "下载生成图片")
        return try GeneratedImage(data: image)
    }
}

public extension Workspace {
    func saveImage(_ image: GeneratedImage) throws -> String {
        let path = "outputs/images/" + UUID().uuidString.lowercased() + "." + image.fileExtension
        let url = try resolve(path, writing: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try image.data.write(to: url, options: .withoutOverwriting)
        return path
    }
}
