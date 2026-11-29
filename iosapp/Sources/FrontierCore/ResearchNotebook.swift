import Foundation

public struct ResearchQuestion: Codable, Identifiable, Sendable { public var id: String; public var question: String }
public struct ResearchSource: Codable, Identifiable, Sendable {
    public var id: String; public var url: String; public var title: String; public var text: String
    public var offset: Int; public var total: Int; public var kind: String; public var accessedAt: Date
}
public struct EvidenceNote: Codable, Identifiable, Sendable {
    public var id = UUID(); public var questionID: String; public var sourceID: String; public var finding: String; public var quote: String
}
public struct ResearchAttempt: Codable, Sendable { var tool: String; var identity: String; var revision: Int; var success = false }
public struct ResearchReview: Codable, Sendable { public var status: String; public var assessment: String; public var limitations: String; var version: Int }
public struct ResearchNotebook: Codable, Sendable {
    public var id = UUID()
    public var goal: String
    public var scope: ResearchScope
    public private(set) var phase = "planning"
    public private(set) var questions: [ResearchQuestion] = []
    public private(set) var sources: [ResearchSource] = []
    public private(set) var notes: [EvidenceNote] = []
    public private(set) var queries: [String] = []
    public private(set) var attempts: [ResearchAttempt] = []
    public private(set) var followups: [String] = []
    public private(set) var review: ResearchReview?
    public private(set) var revision = 1
    public private(set) var version = 0
    public private(set) var report = ""
    public private(set) var reportPath = ""
    public private(set) var evidencePath = ""
    public private(set) var revisions: [String] = []
    public var done: Bool { phase == "complete" || phase == "limited" }
    public var phaseTitle: String {
        switch phase { case "planning": "拆解问题"; case "collecting": "收集证据"; case "writing": "复核与撰写"; case "complete": "研究完成"; case "limited": "已生成受限报告"; default: "研究已暂停" }
    }
    public init(goal: String, scope: ResearchScope) { self.goal = goal; self.scope = scope }
    private mutating func changed() { version += 1; review = nil; phase = "collecting" }
    public mutating func pause() { if !done { phase = "paused" } }
    public mutating func continueWith(_ request: String) {
        if done { revisions.append(reportPath); revision += 1 }
        followups.append(request); followups = Array(followups.suffix(8)); changed()
    }
    public mutating func plan(_ args: JSONValue, extend: Bool = false) throws -> String {
        let additions = args["questions"].array.map(\.string)
        guard !additions.isEmpty, additions.count <= 6, additions.allSatisfy({ !$0.trimmed.isEmpty && $0.count <= 300 }) else { throw FAError("请提供 1–6 个简短研究问题，每个不超过 300 字符") }
        guard extend ? !questions.isEmpty && questions.count + additions.count <= 12 : notes.isEmpty else { throw FAError("已有证据请使用 extend_research 补充原计划；最多 12 个问题") }
        var next = extend ? questions : []
        for question in additions {
            guard !next.contains(where: { $0.question.normalized == question.normalized }) else { throw FAError("研究问题重复，请合并相近问题") }
            next.append(ResearchQuestion(id: "Q\(next.count + 1)", question: question.trimmed))
        }
        questions = next; changed(); return try JSONValue.encode(questions).json()
    }
    public mutating func beforeRead(_ tool: String, args: JSONValue) throws {
        guard !(scope == .documents && tool.hasPrefix("web_")) else { throw FAError("当前仅研究导入资料，不允许联网检索") }
        guard !questions.isEmpty else { throw FAError("请先 research_plan 拆解研究问题") }
        let search = tool == "web_search" || tool == "search_files"
        let target = try args.text(search ? "query" : tool == "web_open" ? "url" : "path", limit: 2048)
        let identity = (search ? target.normalized.lowercased() : Endpoint.canonical(target)) + "@\(args["offset"].int)@\(args["path"].string)"
        guard attempts.filter({ $0.tool == tool && $0.identity == identity && $0.revision == revision }).count < 2 else { throw FAError("相同查询或正文位置已尝试两次，请换关键词、来源或使用 next_offset") }
        guard search || sources.count < 32 else { throw FAError("来源已达 32 份，请完成复核或说明缺口") }
        attempts.append(ResearchAttempt(tool: tool, identity: identity, revision: revision))
    }
    public mutating func observed(_ tool: String, args: JSONValue, result: JSONValue) throws -> JSONValue {
        if !attempts.isEmpty { attempts[attempts.count - 1].success = true }
        if tool == "web_search" {
            let query = args["query"].string.normalized.lowercased()
            if !queries.contains(query) { queries.append(query); changed() }
            return result
        }
        if tool == "search_files" { return result }
        let body = try result.text("text", limit: 30_000), url = try result.text("url", limit: 2048)
        if tool == "web_open" {
            let parsed = try Endpoint.web(url)
            if ["bing.com", "www.bing.com", "google.com", "www.google.com"].contains(parsed.host ?? "") && parsed.path.hasPrefix("/search") { throw FAError("搜索结果不能作正文证据，请打开原始网页") }
        }
        let existing = sources.first { Endpoint.canonical($0.url) == Endpoint.canonical(url) && $0.text == body && $0.offset == result["text_start"].int }
        let sourceID: String
        if let existing { sourceID = existing.id } else {
            sourceID = "S\(sources.count + 1)"
            sources.append(ResearchSource(id: sourceID, url: url, title: result["title"].string, text: body, offset: result["text_start"].int, total: result["total_chars"].int, kind: tool == "web_open" ? "web" : "file", accessedAt: Date())); changed()
        }
        var output = result; output["source_id"] = .string(sourceID); output["evidence_hint"] = "请摘录本页连续原文到 record_evidence，报告引用使用 [S编号]"; return output
    }
    public mutating func record(_ args: JSONValue) throws -> String {
        let q = try args.text("question_id", limit: 10), s = try args.text("source_id", limit: 10)
        guard questions.contains(where: { $0.id == q }), let source = sources.first(where: { $0.id == s }) else { throw FAError("请使用已有 Q 问题编号和实际读取的 S 来源编号") }
        let finding = try args.text("finding", limit: 1200), quote = try args.text("quote", limit: 1500)
        guard quote.normalized.count >= 12, source.text.normalized.contains(quote.normalized) else { throw FAError("摘录必须是该来源已读取正文中的连续原文，至少 12 字符") }
        if notes.contains(where: { $0.questionID == q && $0.sourceID == s && $0.finding == finding }) { return "证据已经记录" }
        guard notes.count < 64 else { throw FAError("证据已达 64 条，请复核并完成报告") }
        notes.append(EvidenceNote(questionID: q, sourceID: s, finding: finding, quote: quote)); changed(); return "已记录 \(q) ← [\(s)]"
    }
    public func gaps(citations: Set<String>? = nil) -> [String] {
        let effective = notes.filter { citations == nil || citations!.contains($0.sourceID) }
        let noted = Set(effective.map(\.sourceID)); let cited = sources.filter { noted.contains($0.id) }
        var gaps: [String] = []
        if questions.isEmpty { gaps.append("尚未建立研究计划") }
        if scope == .web {
            if queries.count < 2 { gaps.append("缺少两次不同角度的检索") }
            let web = cited.filter { $0.kind == "web" }
            let hosts = Set(web.compactMap { URL(string: $0.url)?.host?.lowercased().replacingOccurrences(of: "www.", with: "", options: .anchored) })
            if web.count < 2 || hosts.count < 2 { gaps.append("缺少至少两个站点的正文证据；不同站点也需判断来源独立性") }
        }
        for q in questions {
            let supporting = effective.filter { $0.questionID == q.id }
            if !supporting.contains(where: { note in scope != .documents || sources.contains { $0.id == note.sourceID && $0.kind == "file" && $0.url.hasPrefix("inputs/") } }) { gaps.append("\(q.id) 尚无符合范围的证据") }
        }
        return gaps
    }
    public mutating func assess(_ args: JSONValue) throws -> String {
        let status = try args.text("status", limit: 20), assessment = try args.text("assessment", limit: 4000)
        let limitations = args["limitations"].string.trimmed
        guard ["ready", "needs_more", "limited"].contains(status), limitations.count <= 3000 else { throw FAError("复核状态或局限说明无效") }
        if status == "ready", !gaps().isEmpty { throw FAError(gaps().joined(separator: "；")) }
        if status == "limited" {
            guard attempts.filter({ $0.revision == revision && (scope == .web || $0.identity.hasPrefix("inputs/") || $0.tool == "search_files" && !$0.identity.contains("outputs/")) }).count >= 2, limitations.count >= 12 else { throw FAError("受限报告需要至少两次资料检索或阅读尝试，并具体说明至少 12 字符的限制") }
        }
        review = ResearchReview(status: status, assessment: assessment, limitations: limitations, version: version)
        phase = status == "needs_more" ? "collecting" : "writing"
        return "复核已保存。\(gaps().joined(separator: "；"))"
    }
    public mutating func finish(_ args: JSONValue, workspace: Workspace) throws -> String {
        guard let review, review.version == version, ["ready", "limited"].contains(review.status) else { throw FAError("请先 review_research 复核当前证据，状态须为 ready 或 limited") }
        let content = try args.text("content", limit: 40_000)
        let ids = Set(Self.matches("\\[(S[0-9]+)\\]", content, group: 1))
        let valid = Set(notes.map(\.sourceID))
        guard ids.isSubset(of: valid) else { throw FAError("报告引用了未记录证据的来源编号") }
        if review.status == "ready", !gaps(citations: ids).isEmpty { throw FAError("报告引用未覆盖已复核的问题：" + gaps(citations: ids).joined(separator: "；")) }
        let urls = Set(sources.filter { $0.kind == "web" }.map { Endpoint.canonical($0.url) })
        for raw in Self.matches("https?://[^\\s<>\\[\\]()]+", content) {
            let url = raw.trimmingCharacters(in: CharacterSet(charactersIn: "。，；,.!！"))
            guard urls.contains(Endpoint.canonical(url)) else { throw FAError("报告包含未实际读取的网址，请使用已有来源") }
        }
        var final = scope == .documents ? "> 仅依据导入资料，未进行外部联网核实。\n\n" : ""
        if review.status == "limited" { final += "> 资料受限：本报告包含未解决的问题，请结合下方局限阅读。\n\n" }
        final += content + "\n\n## 研究复核\n\n" + review.assessment
        if !review.limitations.isEmpty { final += "\n\n**局限**\n\n" + review.limitations }
        if review.status == "limited", !gaps().isEmpty { final += "\n\n**待补充**\n\n" + gaps().map { "- " + $0 }.joined(separator: "\n") }
        final += "\n\n## 实际读取的来源\n\n" + sources.filter { ids.contains($0.id) }.map { "- [\($0.id)] \($0.title.replacingOccurrences(of: "\n", with: " ")) — \($0.url)" }.joined(separator: "\n")
        let base = "outputs/research-\(id.uuidString.prefix(8))-r\(revision)"
        var next = self; next.report = final; next.reportPath = base + ".md"; next.evidencePath = base + "-evidence.json"; next.phase = review.status == "limited" ? "limited" : "complete"
        // Write both artifacts as a single directory rename so failures cannot leave half a report.
        let folder = "outputs/research-\(id.uuidString.prefix(8))-r\(revision)"
        next.reportPath = folder + "/report.md"; next.evidencePath = folder + "/evidence.json"
        let destination = try workspace.resolve(next.reportPath, writing: true).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: destination.path) {
            let saved = try JSONDecoder().decode(Self.self, from: Data(contentsOf: destination.appendingPathComponent("evidence.json")))
            guard saved.id == id, saved.revision == revision, saved.version == version, saved.report == final,
                  try workspace.read(saved.reportPath) == final else { throw FAError("报告版本已存在且内容不同，请继续研究创建新版") }
            self = saved; return "报告与证据已保存：\(reportPath)"
        }
        let staging = workspace.root.appendingPathComponent(".export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: staging) }
        try Data(final.utf8).write(to: staging.appendingPathComponent("report.md"))
        try JSONEncoder().encode(next).write(to: staging.appendingPathComponent("evidence.json"))
        try FileManager.default.moveItem(at: staging, to: destination)
        self = next; return "报告已保存到 \(reportPath)，证据已保存到 \(evidencePath)"
    }
    private static func matches(_ pattern: String, _ value: String, group: Int = 0) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap { Range($0.range(at: group), in: value).map { String(value[$0]) } }
    }
    public func context() throws -> String {
        var value = try JSONValue.encode(self)
        // Full source snapshots stay on device; send metadata and verified notes to the model.
        value["sources"] = .array(sources.map { ["id": .string($0.id), "url": .string($0.url), "title": .string($0.title), "offset": .number(Double($0.offset))] })
        value["report"] = .null; value["attempts"] = .null
        return try value.json()
    }
}
