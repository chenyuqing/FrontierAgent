import Foundation
import FrontierCore
import FrontierCodex

@MainActor final class FixtureWeb: WebReading {
    let quote = "A reliable research report checks original source passages and clearly records remaining uncertainty."
    private(set) var searches: [String] = []
    private(set) var pages: [String] = []
    func search(_ query: String) async throws -> JSONValue {
        searches.append(query)
        if searches.count == 1 { throw FAError("搜索页面暂时没有可读取结果，请换一个查询") }
        return ["query": .string(query), "results": [["title":"Fixture source", "url":"https://example.org/study", "snippet":"Search excerpts are not evidence."]]]
    }
    func open(_ url: String, offset: Int) async throws -> JSONValue {
        guard ["https://example.org/study", "https://example.net/review"].contains(url) else { throw FAError("Unexpected source") }
        pages.append(url)
        return try Workspace.page(quote, url: url, title: "Fixture primary source", offset: offset)
    }
    func cancel() {}
}
@MainActor func webIntegration(runtime: EmbeddedCodex, settings: ConnectionSettings, root: URL) async throws {
    let web = FixtureWeb()
    func action(_ name: String, _ args: JSONValue) throws -> JSONValue { ["name": .string(name), "arguments_json": .string(try args.json())] }
    func reply(_ calls: [JSONValue]) -> JSONValue { ["content": "", "tool_calls": .array(calls)] }
    FixtureProtocol.state.set(try [
        reply([action("research_plan", ["questions": ["How should a reliable report use original evidence?"]])]),
        reply([action("web_search", ["query": "first query"])]),
        reply([action("web_search", ["query": "primary research evidence"]), action("web_search", ["query": "research uncertainty counterexamples"])]),
        reply([action("web_open", ["url": "https://example.org/study"]), action("web_open", ["url": "https://example.net/review"])]),
        reply([action("record_evidence", ["question_id": "Q1", "source_id": "S1", "finding": "Read original evidence.", "quote": .string(web.quote)]), action("record_evidence", ["question_id": "Q1", "source_id": "S2", "finding": "Record uncertainty.", "quote": .string(web.quote)])]),
        reply([action("review_research", ["status": "ready", "assessment": "Two source pages were read and both quotations checked.", "limitations": "Synthetic web fixture only; not a live browser or source independence test."])]),
        reply([action("finalize_answer", ["content": "# Research result\n\nRead the original evidence and record uncertainty [S1] [S2]."])])
    ])
    let store = try SessionStore(root: root.appendingPathComponent("web-sessions"))
    var session = ResearchSession(); session.scope = .web
    let model = CodexCliClient(settings: settings, key: "fixture-key", runtime: runtime)
    let engine = try AgentEngine(session: session, store: store, model: model, web: web)
    await engine.run("Research evidence quality using web sources and cite the report.")
    guard let notebook = engine.session.notebook, notebook.done, notebook.queries.count == 2,
          notebook.sources.count == 2, notebook.notes.count == 2,
          web.searches.count == 3, web.pages.count == 2,
          FixtureProtocol.state.requests.count == 7 else {
        throw FAError("Real CLI web research failed: " + engine.session.status + " " + (engine.session.messages.last?.text ?? ""))
    }
    let steps = engine.session.messages.filter { $0.role == "tool" }
    guard steps.count == 10, steps.filter({ $0.success == false }).count == 1,
          steps.first(where: { $0.success == false })?.detail?.contains("换一个查询") == true,
          !steps.contains(where: { $0.detail == "null" || $0.text == "null" }),
          try store.load(session.id).notebook?.done == true,
          try store.workspace(session.id).read(notebook.reportPath).contains("[S2]") else { throw FAError("Web evidence, failure display, or persistence checks failed") }
    print("PASS: real CLI web workflow: 7 turns, 10 FA actions, search failure → different queries → two pages → quoted evidence → reviewed cited report. Model and web are fixtures, no live network research claimed.")
}
