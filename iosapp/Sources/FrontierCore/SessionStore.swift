import Foundation

public struct SessionSummary: Codable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var updatedAt: Date
    public var mode: WorkMode
    public var state: String
    public var preview: String
    public init(_ session: ResearchSession) {
        id = session.id; title = session.title; updatedAt = session.updatedAt; mode = session.mode
        state = session.running || session.retryRequest != nil ? "中断" : session.messages.isEmpty ? "草稿" : "完成"
        preview = String((session.messages.last(where: { ["assistant", "report", "user"].contains($0.role) })?.text ?? session.draft).prefix(120))
    }
}

/// All disk operations are serialized. During a run the engine owns the full session;
/// the UI writes only the separate draft. A stale engine snapshot cannot replace user input.
public final class SessionStore: @unchecked Sendable {
    public let root: URL
    private let queue = DispatchQueue(label: "ai.frontier.session-store", qos: .userInitiated)
    private var index: [UUID: SessionSummary]?
    private var deleted = Set<UUID>()
    private var warnings: [String] = []
    private var indexURL: URL { root.appendingPathComponent("session-index.json") }
    private var dirtyURL: URL { root.appendingPathComponent("session-index-dirty") }
    public init(root: URL) throws {
        self.root = root
        for directory in ["sessions", "drafts"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
    }
    public func workspace(_ id: UUID) throws -> Workspace { try Workspace(root: root.appendingPathComponent("workspaces/" + id.uuidString)) }
    private func sessionURL(_ id: UUID) -> URL { root.appendingPathComponent("sessions/" + id.uuidString + ".json") }
    private func draftURL(_ id: UUID) -> URL { root.appendingPathComponent("drafts/" + id.uuidString + ".txt") }
    private func encode<T: Encodable>(_ value: T, to url: URL) throws { try JSONEncoder().encode(value).write(to: url, options: .atomic) }
    private func ensureIndex() throws {
        if index != nil { return }
        if !FileManager.default.fileExists(atPath: dirtyURL.path),
           let data = try? Data(contentsOf: indexURL), let values = try? JSONDecoder().decode([SessionSummary].self, from: data),
           Set(values.map(\.id)).count == values.count {
            index = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0) }); return
        }
        var rebuilt: [UUID: SessionSummary] = [:]
        for url in try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("sessions"), includingPropertiesForKeys: nil) where url.pathExtension == "json" {
            do {
                let value = try JSONDecoder().decode(ResearchSession.self, from: Data(contentsOf: url))
                guard url.lastPathComponent == value.id.uuidString + ".json" else { throw FAError("会话标识不匹配") }
                rebuilt[value.id] = SessionSummary(value)
            } catch { warnings.append("无法读取历史记录 \(url.lastPathComponent)，原文件已保留") }
        }
        index = rebuilt
        writeIndex()
    }
    private func writeIndex() {
        // The session file is authoritative. Leave the dirty marker in place if
        // publishing its derived index fails, so a fresh store will rebuild it.
        do {
            try encode(Array((index ?? [:]).values), to: indexURL)
            if FileManager.default.fileExists(atPath: dirtyURL.path) { try FileManager.default.removeItem(at: dirtyURL) }
        } catch {
            let warning = "历史索引暂时无法写入，下次打开时将从会话重建"
            if !warnings.contains(warning) { warnings.append(warning) }
        }
    }
    private func saveUnlocked(_ session: ResearchSession) throws {
        guard !deleted.contains(session.id) else { return }
        try ensureIndex()
        try Data().write(to: dirtyURL, options: .atomic)
        do {
            try encode(session, to: sessionURL(session.id))
            index?[session.id] = SessionSummary(session)
            writeIndex()
        } catch { index = nil; throw error }
    }
    public func save(_ session: ResearchSession) throws { try queue.sync { try saveUnlocked(session) } }
    /// Enqueue synchronously so UI save order is fixed before returning to its actor.
    public func enqueueSave(_ session: ResearchSession, completion: @escaping @Sendable (String?) -> Void) {
        queue.async {
            do { try self.saveUnlocked(session); completion(nil) }
            catch { completion(safeError(error)) }
        }
    }
    public func enqueueDraft(_ text: String, id: UUID, completion: @escaping @Sendable (String?) -> Void) {
        queue.async {
            do {
                guard !self.deleted.contains(id) else { completion(nil); return }
                try Data(text.utf8).write(to: self.draftURL(id), options: .atomic); completion(nil)
            } catch { completion(safeError(error)) }
        }
    }
    public func saveAsync(_ session: ResearchSession) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { do { try self.saveUnlocked(session); continuation.resume() } catch { continuation.resume(throwing: error) } }
        }
    }
    public func saveDraft(_ text: String, id: UUID) throws {
        try queue.sync {
            guard !deleted.contains(id) else { return }
            try Data(text.utf8).write(to: draftURL(id), options: .atomic)
        }
    }
    public func summaries() throws -> [SessionSummary] {
        try queue.sync { try ensureIndex(); return Array(index!.values).sorted { $0.updatedAt > $1.updatedAt } }
    }
    public func summariesAsync() async throws -> [SessionSummary] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { try self.ensureIndex(); continuation.resume(returning: Array(self.index!.values).sorted { $0.updatedAt > $1.updatedAt }) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }
    public func takeWarnings() -> [String] { queue.sync { defer { warnings = [] }; return warnings } }
    /// Compatibility / diagnostics only. The application history uses summaries().
    public func sessions() throws -> [ResearchSession] {
        try queue.sync {
            try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("sessions"), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(ResearchSession.self, from: Data(contentsOf: $0)) }
                .sorted { $0.updatedAt > $1.updatedAt }
        }
    }
    private func loadUnlocked(_ id: UUID) throws -> ResearchSession {
        var session = try JSONDecoder().decode(ResearchSession.self, from: Data(contentsOf: sessionURL(id)))
        guard session.id == id else { throw FAError("会话标识不匹配，原文件已保留") }
        if let draft = try? String(contentsOf: draftURL(id), encoding: .utf8) { session.draft = draft }
        if session.running {
            session.running = false; session.notebook?.pause()
            if let notebook = session.notebook, notebook.done, session.pendingTools == nil {
                session.pendingRequest = nil
                if !session.messages.contains(where: { $0.role == "report" && $0.text == notebook.report }) { session.messages.append(TranscriptItem(role: "report", text: notebook.report, researchID: notebook.id)) }
                session.status = notebook.phaseTitle
            } else { session.status = "上次任务中断，已保留进度，可点击“重试上次请求”" }
            try saveUnlocked(session)
        }
        return session
    }
    public func load(_ id: UUID) throws -> ResearchSession { try queue.sync { try loadUnlocked(id) } }
    public func loadAsync(_ id: UUID) async throws -> ResearchSession {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { do { continuation.resume(returning: try self.loadUnlocked(id)) } catch { continuation.resume(throwing: error) } }
        }
    }
    public func delete(_ id: UUID) throws {
        try queue.sync {
            let base = root.standardizedFileURL.resolvingSymlinksInPath()
            let paths = [base.appendingPathComponent("workspaces/" + id.uuidString), sessionURL(id), draftURL(id)]
            for path in paths { guard path.resolvingSymlinksInPath().path == path.path else { throw FAError("会话路径无效，未删除") } }
            try ensureIndex(); try Data().write(to: dirtyURL, options: .atomic)
            do {
                for path in paths where FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
                deleted.insert(id); index?.removeValue(forKey: id); writeIndex()
            } catch { index = nil; throw error }
        }
    }
}
