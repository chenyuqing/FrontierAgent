import Foundation

public enum WorkMode: String, Codable, CaseIterable, Sendable {
    case chat, web, research
    public var title: String { switch self { case .chat: "普通对话"; case .web: "联网问答"; case .research: "深度研究" } }
    public var detail: String { switch self { case .chat: "按需联网"; case .web: "优先查证"; case .research: "计划、证据与报告" } }
}
public enum ResearchScope: String, Codable, CaseIterable, Sendable {
    case web, documents
    public var title: String { self == .web ? "联网与资料" : "仅导入资料" }
}
public struct TranscriptItem: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var role: String
    public var text: String
    public var detail: String?
    public var success: Bool?
    public var researchID: UUID?
    public var imagePath: String?
    public var toolName: String?
    public var toolTarget: String?
    public var elapsedSeconds: Double?
    public init(role: String, text: String, detail: String? = nil, success: Bool? = nil, researchID: UUID? = nil) {
        self.role = role; self.text = text; self.detail = detail; self.success = success; self.researchID = researchID
    }
}
public struct ResearchSession: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var title = "新的研究"
    public var updatedAt = Date()
    public var mode = WorkMode.research
    public var scope = ResearchScope.web
    public var draft = ""
    public var plan = ""
    public var status = "准备就绪"
    public var messages: [TranscriptItem] = []
    public var history: [JSONValue] = []
    public var notebook: ResearchNotebook?
    public var running = false
    public var modelIdentity: String?
    public var pendingTools: PendingToolGroup?
    public var requestImagePrompts: [String]?
    public var uncertainImageRequest: Bool?
    public var checkpointAt: Date?
    public var pendingRequest: String?
    public var pendingRequestStarted: Bool?
    public var retryRequest: String? {
        if let pendingRequest, !pendingRequest.trimmed.isEmpty { return pendingRequest }
        // Older sessions stored failures as a notice, without an explicit retry field.
        guard messages.last?.role == "notice" || status.hasPrefix("上次任务中断") else { return nil }
        return messages.last(where: { $0.role == "user" })?.text
    }
    public init() {}
}
public struct ConnectionSettings: Codable, Equatable, Sendable {
    public enum Transport: String, Codable, CaseIterable, Sendable {
        case chatCompletions, responses, codexCLI
        public var title: String { switch self { case .chatCompletions: "直接接口 · Chat Completions"; case .responses: "直接接口 · Responses"; case .codexCLI: "内置 Codex CLI" } }
    }
    public var endpoint = "https://api.deepseek.com/v1"
    public var model = ""
    public var transport = Transport.chatCompletions
    public var effort = ""
    public var streaming: Bool?
    public init() {}
    public func url() throws -> URL { try Endpoint.model(endpoint, transport: transport) }
}
public enum Endpoint {
    public static func resource(_ value: String, path: String) throws -> URL {
        let base = try model(value, transport: .responses).deletingLastPathComponent()
        return base.appendingPathComponent(path)
    }
    public static func model(_ value: String, transport: ConnectionSettings.Transport) throws -> URL {
        let clean = value.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var c = URLComponents(string: clean), c.scheme?.lowercased() == "https", let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil else {
            throw FAError("请填写 HTTPS 接口地址，不要包含密钥、查询参数或锚点")
        }
        for suffix in ["/chat/completions", "/responses", "/images/generations", "/models"] where c.path.hasSuffix(suffix) { c.path.removeLast(suffix.count); break }
        c.path += transport == .chatCompletions ? "/chat/completions" : "/responses"
        guard let url = c.url else { throw FAError("接口地址格式不正确") }; return url
    }
    public static func web(_ value: String) throws -> URL {
        guard let c = URLComponents(string: value.trimmed), c.scheme?.lowercased() == "https", let host = c.host?.lowercased(),
              c.user == nil, c.password == nil, !host.isEmpty, host != "localhost", !host.hasSuffix(".localhost"),
              !host.hasSuffix(".local"), !host.contains(":"), !host.allSatisfy({ $0.isNumber || $0 == "." }), let url = c.url else {
            throw FAError("资料浏览只支持公开 HTTPS 网站，不访问本机或 IP 地址")
        }
        return url
    }
    public static func canonical(_ value: String) -> String {
        guard var c = URLComponents(string: value) else { return value }; c.fragment = nil
        return (c.string ?? value).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
