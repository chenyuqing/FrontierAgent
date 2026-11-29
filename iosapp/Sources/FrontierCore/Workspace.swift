import Foundation

public struct WorkspaceFile: Codable, Identifiable, Sendable {
    public var path: String; public var bytes: Int
    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var isImage: Bool { ["png", "jpg", "jpeg", "webp"].contains((path as NSString).pathExtension.lowercased()) }
}
public struct Workspace: Sendable {
    public static let maxBytes = 1_048_576
    public let root: URL
    public init(root: URL) throws {
        let prepared = root.standardizedFileURL
        for directory in ["inputs", "outputs"] { try FileManager.default.createDirectory(at: prepared.appendingPathComponent(directory), withIntermediateDirectories: true) }
        self.root = prepared.resolvingSymlinksInPath()
    }
    public func resolve(_ path: String, writing: Bool = false) throws -> URL {
        let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
        guard pieces.count >= 2, !pieces.contains(".."), !pieces.contains("."), !pieces.contains(""), !path.contains("\\"), !path.contains("\0"),
              writing ? pieces[0] == "outputs" : ["inputs", "outputs"].contains(String(pieces[0])) else { throw FAError("只能使用工作区 inputs/ 或 outputs/ 下的相对文件路径；生成文件写入 outputs/") }
        var ancestor = root
        for component in pieces {
            ancestor.appendPathComponent(String(component))
            if (try? FileManager.default.attributesOfItem(atPath: ancestor.path)[.type]) as? FileAttributeType == .typeSymbolicLink { throw FAError("不允许通过符号链接访问文件") }
        }
        let url = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(root.path + "/"), url.path.hasPrefix(root.appendingPathComponent(String(pieces[0])).path + "/") else { throw FAError("文件路径超出当前工作区") }
        return url
    }
    public static func decodeText(_ bytes: Data) throws -> String {
        guard bytes.count <= maxBytes else { throw FAError("单个文件最多 1 MB，请拆分后导入") }
        guard let text = String(data: bytes, encoding: .utf8), !text.contains("\0"), !text.hasPrefix("%PDF"), !text.hasPrefix("PK\u{3}\u{4}") else { throw FAError("支持 UTF-8 文本、Markdown、CSV、JSON；PDF / Office 请先转为文本") }
        return text
    }
    public func read(_ path: String) throws -> String {
        let url = try resolve(path)
        // Generated evidence bundles contain several source snapshots; input limits stay 1 MB.
        let evidence = path.hasPrefix("outputs/research-") && path.hasSuffix("/evidence.json")
        let limit = evidence ? 8_388_608 : Self.maxBytes
        guard (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0 <= limit else { throw FAError("文件超过读取上限") }
        let data = try Data(contentsOf: url)
        if evidence {
            guard data.count <= limit, let text = String(data: data, encoding: .utf8), !text.contains("\0") else { throw FAError("证据文件无效") }
            return text
        }
        return try Self.decodeText(data)
    }
    public static func page(_ text: String, url: String, title: String, offset: Int, path: String? = nil) throws -> JSONValue {
        let chars = Array(text)
        guard offset >= 0, offset <= chars.count else { throw FAError("正文位置超出范围，请使用返回的 next_offset") }
        var end = min(chars.count, offset + 16_000)
        while true {
            var page: JSONValue = ["url": .string(url), "title": .string(title), "text": .string(String(chars[offset..<end])), "text_start": .number(Double(offset)), "total_chars": .number(Double(chars.count)), "next_offset": end < chars.count ? .number(Double(end)) : .null]
            if let path { page["path"] = .string(path) }
            if try page.json().count <= 22_000 || end <= offset + 1 { return page }
            end = offset + max(1, (end - offset) * 3 / 4)
        }
    }
    public func readPage(_ path: String, offset: Int = 0) throws -> JSONValue { try Self.page(read(path), url: path, title: path, offset: offset, path: path) }
    public func list() throws -> [WorkspaceFile] {
        var files: [WorkspaceFile] = []
        for name in ["inputs", "outputs"] {
            guard let walker = FileManager.default.enumerator(at: root.appendingPathComponent(name), includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { continue }
            var count = 0
            for case let url as URL in walker {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                if info.isSymbolicLink == true { walker.skipDescendants(); continue }
                if info.isRegularFile == true {
                    let canonical = url.resolvingSymlinksInPath()
                    guard canonical.path.hasPrefix(root.path + "/") else { continue }
                    files.append(WorkspaceFile(path: String(canonical.path.dropFirst(root.path.count + 1)), bytes: info.fileSize ?? 0)); count += 1
                    if count >= 100 { break }
                }
            }
        }
        return files.sorted { $0.path < $1.path }
    }
    @discardableResult public func write(_ path: String, content: String) throws -> String {
        let bytes = Data(content.utf8); guard bytes.count <= Self.maxBytes else { throw FAError("单个文件最多 1 MB") }
        let url = try resolve(path, writing: true)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw FAError("同名文件已经存在，请选择新文件名") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: [.withoutOverwriting]); return "已保存 \(path)（\(bytes.count) 字节）"
    }
    @discardableResult public func importText(name: String, data: Data) throws -> String {
        _ = try Self.decodeText(data)
        var clean = String(String(name.map { $0.isLetter || $0.isNumber || "._-".contains($0) ? $0 : "_" }).suffix(100))
        if clean.isEmpty || clean == "." || clean == ".." { clean = "input.txt" }
        var path = "inputs/" + clean
        if FileManager.default.fileExists(atPath: try resolve(path).path) { path = "inputs/" + UUID().uuidString.prefix(8) + "-" + clean }
        try data.write(to: resolve(path), options: [.withoutOverwriting]); return path
    }
    public func search(query: String, path: String = "", offset: Int = 0) throws -> JSONValue {
        guard !query.trimmed.isEmpty, query.count <= 200, offset >= 0, offset <= Self.maxBytes else { throw FAError("检索词需要 1–200 个字符，检索位置必须有效") }
        let candidates = try path.isEmpty ? list().filter { $0.path.hasPrefix("inputs/") }.map(\.path) : [path]
        var matches: [JSONValue] = []; var count = 0; var more = false
        outer: for candidate in candidates {
            let text = try read(candidate); var begin = text.startIndex
            while let range = text.range(of: query.trimmed, options: [.caseInsensitive, .literal], range: begin..<text.endIndex) {
                defer { begin = range.upperBound }
                count += 1; if count <= offset { continue }
                if matches.count >= 8 { more = true; break outer }
                let start = text.index(range.lowerBound, offsetBy: -100, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(range.upperBound, offsetBy: 180, limitedBy: text.endIndex) ?? text.endIndex
                matches.append(["path": .string(candidate), "match_offset": .number(Double(text.distance(from: text.startIndex, to: range.lowerBound))), "read_offset": .number(Double(text.distance(from: text.startIndex, to: start))), "snippet": .string(String(text[start..<end]))])
            }
        }
        return ["query": .string(query), "matches": .array(matches), "next_offset": more ? .number(Double(offset + matches.count)) : .null, "hint": "片段仅用于定位，请用 read_file(path, offset=read_offset) 读取正文后记录证据"]
    }
}

public struct SessionStore: Sendable {
    public let root: URL
    public init(root: URL) throws { self.root = root; try FileManager.default.createDirectory(at: root.appendingPathComponent("sessions"), withIntermediateDirectories: true) }
    public func workspace(_ id: UUID) throws -> Workspace { try Workspace(root: root.appendingPathComponent("workspaces/" + id.uuidString)) }
    public func save(_ session: ResearchSession) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(session).write(to: root.appendingPathComponent("sessions/" + session.id.uuidString + ".json"), options: [.atomic])
    }
    public func delete(_ id: UUID) throws {
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let paths = [base.appendingPathComponent("workspaces/" + id.uuidString),
                     base.appendingPathComponent("sessions/" + id.uuidString + ".json")]
        // Validate both paths before removing anything; never follow a replaced parent directory.
        for path in paths {
            guard path.resolvingSymlinksInPath().path == path.path else { throw FAError("会话路径无效，未删除") }
        }
        for path in paths where FileManager.default.fileExists(atPath: path.path) {
            try FileManager.default.removeItem(at: path)
        }
    }
    public func sessions() throws -> [ResearchSession] {
        try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("sessions"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(ResearchSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    public func load(_ id: UUID) throws -> ResearchSession {
        var session = try JSONDecoder().decode(ResearchSession.self, from: Data(contentsOf: root.appendingPathComponent("sessions/" + id.uuidString + ".json")))
        if session.running {
            session.running = false; session.notebook?.pause()
            if let notebook = session.notebook, notebook.done {
                session.pendingRequest = nil
                if !session.messages.contains(where: { $0.role == "report" && $0.text == notebook.report }) { session.messages.append(TranscriptItem(role: "report", text: notebook.report, researchID: notebook.id)) }
                session.status = notebook.phaseTitle
            } else { session.status = "上次任务中断，已保留进度，可点击“重试上次请求”" }
            try save(session)
        }
        return session
    }
}
