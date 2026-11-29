import Foundation

public struct ModelGroup: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case chat, image
        public var title: String { self == .chat ? "对话模型" : "生图模型" }
        public var symbol: String { self == .chat ? "bubble.left.and.bubble.right" : "photo.artframe" }
    }
    public var id = UUID()
    public var name: String
    public var kind: Kind
    public var connection: ConnectionSettings
    public var models: [String] = []
    public var imageSize = ""
    public var imageResponseFormat = ""
    public init(name: String, kind: Kind, connection: ConnectionSettings = ConnectionSettings()) {
        self.name = name; self.kind = kind; self.connection = connection
        if kind == .image { self.connection.endpoint = ""; self.connection.model = "" }
    }
    public func validate() throws {
        guard !name.trimmed.isEmpty, name.count <= 80 else { throw FAError("请填写 1–80 字符的模型组名称") }
        _ = try Endpoint.resource(connection.endpoint, path: kind == .image ? "images/generations" : "models")
        guard !connection.model.trimmed.isEmpty, connection.model.count <= 200 else { throw FAError("请选择或填写模型名称") }
    }
}

/// Keys are stored separately in Keychain. UUIDs remain stable across rename and selection.
public struct ModelConfiguration: Codable, Equatable, Sendable {
    public var groups: [ModelGroup]
    public var chatID: UUID
    public var imageID: UUID?
    public init(legacy: ConnectionSettings = ConnectionSettings()) {
        let group = ModelGroup(name: "默认对话", kind: .chat, connection: legacy)
        groups = [group]; chatID = group.id
    }
    public var chat: ModelGroup { groups.first { $0.id == chatID && $0.kind == .chat } ?? groups.first { $0.kind == .chat }! }
    public var image: ModelGroup? { groups.first { $0.id == imageID && $0.kind == .image } }
    public mutating func normalize() throws {
        guard !groups.isEmpty, groups.count <= 100, Set(groups.map(\.id)).count == groups.count,
              let fallback = groups.first(where: { $0.kind == .chat }) else { throw FAError("模型组配置无效，至少需要一个对话模型组") }
        if !groups.contains(where: { $0.id == chatID && $0.kind == .chat }) { chatID = fallback.id }
        if image == nil { imageID = nil }
    }
    public mutating func remove(_ id: UUID) throws {
        guard let group = groups.first(where: { $0.id == id }) else { return }
        guard group.kind != .chat || groups.filter({ $0.kind == .chat }).count > 1 else { throw FAError("请保留至少一个对话模型组") }
        groups.removeAll { $0.id == id }; try normalize()
    }
}
