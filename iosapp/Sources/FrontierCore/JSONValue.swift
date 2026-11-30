import Foundation

public enum JSONValue: Codable, Sendable, Equatable {
    case object([String: JSONValue]), array([JSONValue]), string(String), number(Double), bool(Bool), null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    public subscript(_ key: String) -> JSONValue {
        get { object[key] ?? .null }
        set { var values = object; values[key] = newValue; self = .object(values) }
    }
    public var object: [String: JSONValue] { if case .object(let v) = self { v } else { [:] } }
    public var array: [JSONValue] { if case .array(let v) = self { v } else { [] } }
    public var string: String { if case .string(let v) = self { v } else { "" } }
    public var int: Int { if case .number(let v) = self, v.isFinite, v >= Double(Int.min), v < Double(Int.max) { Int(v) } else { 0 } }
    public var bool: Bool { self == .bool(true) }
    public func text(_ name: String, limit: Int = 40_000) throws -> String {
        guard case .string(let raw) = self[name], !raw.trimmed.isEmpty, raw.count <= limit else { throw FAError("\(name) 需要 1–\(limit) 个字符") }
        return raw.trimmed
    }
    public init(data: Data) throws { self = try JSONDecoder().decode(Self.self, from: data) }
    public init(json: String) throws { try self.init(data: Data(json.utf8)) }
    public func data(pretty: Bool = false) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }
    public func json() throws -> String { String(decoding: try data(), as: UTF8.self) }
    public static func encode<T: Encodable>(_ value: T) throws -> Self { try Self(data: JSONEncoder().encode(value)) }
}
extension JSONValue: ExpressibleByStringLiteral { public init(stringLiteral v: String) { self = .string(v) } }
extension JSONValue: ExpressibleByIntegerLiteral { public init(integerLiteral v: Int) { self = .number(Double(v)) } }
extension JSONValue: ExpressibleByBooleanLiteral { public init(booleanLiteral v: Bool) { self = .bool(v) } }
extension JSONValue: ExpressibleByArrayLiteral { public init(arrayLiteral v: JSONValue...) { self = .array(v) } }
extension JSONValue: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral v: (String, JSONValue)...) { self = .object(Dictionary(v, uniquingKeysWith: { _, new in new })) }
}
public struct FAError: Error, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
public extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalized: String { split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
}
public func safeError(_ error: Error) -> String {
    if error is CancellationError || (error as? URLError)?.code == .cancelled { return "已停止，进度已保留" }
    if let e = error as? FAError { return e.message }
    if let e = error as? SearchAPIError { return e.message }
    if let e = error as? ModelNetworkError { return e.errorDescription ?? "模型连接中断，进度已保存" }
    if error is DecodingError { return "返回数据格式不兼容，请检查模型的工具调用支持" }
    if let e = error as? URLError {
        if e.code == .networkConnectionLost { return "连接在请求完成前中断，请稍后重试" }
        if e.code == .notConnectedToInternet { return "当前网络不可用，请恢复连接后重试" }
        return e.code == .timedOut ? "网络等待超时，请稍后继续" : "网络连接未完成，请检查网络和接口地址"
    }
    return "操作未完成，请检查存储空间、连接设置后重试"
}
