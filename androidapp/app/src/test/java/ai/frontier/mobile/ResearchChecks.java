package ai.frontier.mobile;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.IOException;
import java.util.*;
import java.util.concurrent.atomic.AtomicInteger;

/** The workflow must reject premature reports, invented sources and unsupported
 * quotes, preserve evidence across resume, and expose partial completion honestly. */
public final class ResearchChecks {
    private static int checks;
    private static void check(boolean value, String why) { checks++; if (!value) throw new AssertionError(why); }
    interface Action { void run() throws Exception; }
    private static void rejects(Action action) throws Exception {
        try { action.run(); throw new AssertionError("invalid research transition accepted"); }
        catch (IOException expected) { checks++; }
    }
    private static JSONObject args(String... values) throws Exception {
        JSONObject result = new JSONObject(); for (int i = 0; i < values.length; i += 2) result.put(values[i], values[i + 1]); return result;
    }
    private static JSONObject plan() throws Exception { return new JSONObject().put("questions", new JSONArray().put("原因是什么？").put("有哪些限制？")); }
    private static JSONObject evidence(String q, String s) throws Exception {
        return args("question_id", q, "source_id", s, "finding", "用于文档，不应依赖生产可用性", "quote", "Reserved examples are for documentation only.");
    }
    private static void source(ResearchState state, String url) throws Exception {
        JSONObject arg = args("url", url); state.beforeRead("web_open", arg);
        state.observe("web_open", arg, new JSONObject().put("url", url).put("title", "Example source")
                .put("text", "Reserved examples are for documentation only. Availability is not guaranteed.").toString(), true);
    }
    private static void search(ResearchState state, String query) throws Exception {
        JSONObject arg = args("query", query); state.beforeRead("web_search", arg); state.observe("web_search", arg, "search", true);
    }
    private static JSONObject review(String status) throws Exception {
        return args("status", status, "assessment", "两份不同机构原始来源在保留用途和适用限制上一致；已检查对应原文，未发现冲突。",
                "limitations", status.equals("limited") ? "网络连接均失败，无法核实研究问题，因此不能得出事实性结论。" : "网页可用性随时间变化，不能保证生产服务。");
    }
    private static String report() { return "# 研究结论\n\n保留域名用于文档示例。[S1]\n\n## 适用限制\n不应依赖其生产可用性。[S2]"; }
    private static JSONObject call(String name, JSONObject args) throws Exception {
        return new JSONObject().put("id", UUID.randomUUID().toString()).put("type", "function")
                .put("function", new JSONObject().put("name", name).put("arguments", args.toString()));
    }
    private static JSONObject calls(JSONObject... items) throws Exception { return new JSONObject().put("content", JSONObject.NULL).put("tool_calls", new JSONArray(Arrays.asList(items))); }

    public static int run() throws Exception {
        checks = 0; Map<String, String> files = new HashMap<>();
        AgentEngine.Tools writer = (name, a) -> {
            if (!name.equals("write_file")) throw new AssertionError("unexpected external tool");
            if (files.putIfAbsent(a.getString("path"), a.getString("content")) != null) throw new IOException("file exists");
            return "saved";
        };
        ResearchState state = new ResearchState("研究示例域名");
        rejects(() -> state.execute("finalize_answer", args("content", "直接回答"), writer));
        rejects(() -> state.beforeRead("web_search", args("query", "no plan")));
        state.execute("research_plan", plan(), writer);
        search(state, "reserved domains"); search(state, "domain production limits");
        check(state.snapshot().getJSONArray("sources").length() == 0, "search snippets counted as sources");
        rejects(() -> state.execute("record_evidence", evidence("Q1", "S1"), writer));
        source(state, "https://one.example/docs"); source(state, "https://two.example/spec");
        rejects(() -> state.execute("record_evidence", evidence("Q1", "S1").put("quote", "fabricated quotation not in any source"), writer));
        state.execute("record_evidence", evidence("Q1", "S1"), writer);
        rejects(() -> state.execute("review_research", review("ready"), writer));
        state.execute("record_evidence", evidence("Q2", "S2"), writer);
        state.execute("review_research", review("ready"), writer);
        rejects(() -> state.execute("finalize_answer", args("content", "没有引用的答案"), writer));
        rejects(() -> state.execute("finalize_answer", args("content", report() + " 假来源 [S99]"), writer));
        rejects(() -> state.execute("finalize_answer", args("content", report() + " https://fake.example/claim"), writer));
        check(files.isEmpty(), "invalid report created a file");
        state.execute("record_evidence", evidence("Q1", "S2"), writer);
        rejects(() -> state.execute("finalize_answer", args("content", report()), writer));
        state.pause("cancel"); ResearchState resumed = new ResearchState(state.snapshot()); resumed.resume();
        check(resumed.snapshot().getJSONArray("notes").length() == 3, "resume lost evidence");
        check(resumed.snapshot().getJSONArray("sources").getJSONObject(0).getString("text").contains("Reserved examples"), "resume lost source text");
        resumed.execute("review_research", review("ready"), writer);
        resumed.execute("finalize_answer", args("content", report()), writer);
        check(resumed.done() && files.size() == 2, "report and evidence were not generated");
        check(resumed.report().contains("https://one.example/docs") && resumed.report().contains("核查记录"), "report lost source attribution or review");
        check(resumed.notebook().getJSONArray("sources").getJSONObject(0).opt("text") == null, "export retained full webpage unnecessarily");

        ResearchState retry = new ResearchState(state.snapshot().put("id", UUID.randomUUID().toString()));
        retry.execute("review_research", review("ready"), writer);
        AgentEngine.Tools partialWriter = (name, a) -> {
            if (a.getString("path").endsWith(".json")) throw new IOException("storage temporarily unavailable");
            return writer.execute(name, a);
        };
        rejects(() -> retry.execute("finalize_answer", args("content", report()), partialWriter));
        String originalPath = retry.snapshot().getString("report_path");
        rejects(() -> retry.execute("finalize_answer", args("content", report()), partialWriter));
        check(retry.snapshot().getString("report_path").equals(originalPath), "identical retry duplicated the report");
        retry.execute("finalize_answer", args("content", report() + "\n补充了适用条件。"), writer);
        check(!retry.snapshot().getString("report_path").equals(originalPath)
                && files.get(retry.snapshot().getString("report_path")).contains("补充了适用条件"), "revised retry returned stale report");
        JSONObject exported = new JSONObject(files.get(retry.snapshot().getString("evidence_path")));
        check(exported.getString("report_path").equals(retry.snapshot().getString("report_path"))
                && exported.getString("phase").equals("complete"), "exported evidence points at mismatched report or unfinished state");

        ResearchState reread = new ResearchState("changed page"); reread.execute("research_plan", plan(), writer);
        source(reread, "https://one.example/docs");
        JSONObject rereadArg = args("url", "https://one.example/docs"); reread.beforeRead("web_open", rereadArg);
        String updated = reread.observe("web_open", rereadArg, new JSONObject().put("url", "https://one.example/docs")
                .put("text", "Updated documentation has a different statement.").toString(), true);
        check(updated.startsWith("FA 来源编号：S2") && reread.snapshot().getJSONArray("sources").length() == 2,
                "updated source reused stale text or source ID could be truncated");
        reread.execute("record_evidence", evidence("Q1", "S1"), writer);
        reread.execute("record_evidence", evidence("Q2", "S2").put("quote", "Updated documentation has a different statement."), writer);
        check(reread.snapshot().getJSONArray("notes").length() == 2, "reread destroyed original or updated quotes");
        reread.beforeRead("web_open", rereadArg.put("offset", 16000));
        String later = reread.observe("web_open", rereadArg, new JSONObject().put("url", "https://one.example/docs")
                .put("text_start", 16000).put("total_chars", 17000).put("text", "Later sections provide additional source evidence.").toString(), true);
        check(later.startsWith("FA 来源编号：S3") && reread.snapshot().getJSONArray("sources").getJSONObject(2).getInt("text_start") == 16000,
                "continuation was blocked as duplicate or lost its source position");

        ResearchState limited = new ResearchState("无法联网的研究"); limited.execute("research_plan", plan(), writer);
        for (String query : new String[]{"first query", "alternative query"}) {
            JSONObject a = args("query", query); limited.beforeRead("web_search", a); limited.observe("web_search", a, "DNS failed", false);
        }
        limited.execute("review_research", review("limited"), writer);
        limited.execute("finalize_answer", args("content", "# 当前无法核实\n检索失败，需要网络恢复后继续。"), writer);
        check(limited.snapshot().getString("phase").equals("limited") && limited.report().contains("尚未完成全部核实"), "limited report masquerades as complete");

        ResearchState duplicate = new ResearchState("duplicate"); duplicate.execute("research_plan", plan(), writer);
        search(duplicate, "one query"); search(duplicate, "  ONE    QUERY ");
        rejects(() -> search(duplicate, "one query"));
        check(duplicate.snapshot().getJSONArray("queries").length() == 1, "duplicate queries inflated research progress");

        AtomicInteger turns = new AtomicInteger(); List<String> visible = new ArrayList<>(); ResearchState workflow = new ResearchState("自然调研问题");
        List<JSONObject> replies = Arrays.asList(new JSONObject().put("content", "普通文字不应结束研究"), calls(call("research_plan", plan())),
                calls(call("web_search", args("query", "first")), call("web_search", args("query", "second"))),
                calls(call("web_open", args("url", "https://one.example/docs")), call("web_open", args("url", "https://two.example/spec"))),
                calls(call("record_evidence", evidence("Q1", "S1")), call("record_evidence", evidence("Q2", "S2"))),
                calls(call("review_research", review("ready"))), calls(call("finalize_answer", args("content", report()))));
        AtomicInteger snapshots = new AtomicInteger();
        new AgentEngine().run((messages, tools) -> {
            check(tools.toString().contains("finalize_answer"), "deep mode missing research tools");
            return replies.get(turns.getAndIncrement());
        }, (name, a) -> switch (name) {
            case "web_search" -> "search";
            case "web_open" -> new JSONObject().put("url", a.getString("url")).put("title", "fixture")
                    .put("text", "Reserved examples are for documentation only.").toString();
            default -> writer.execute(name, a);
        }, new AgentEngine.Observer() {
            public void status(String text) {}
            public void message(String role, String text) { if (role.equals("assistant")) visible.add(text); }
            public void checkpoint(JSONArray history) {}
            public boolean cancelled() { return false; }
            public void researchState(JSONObject state) { snapshots.incrementAndGet(); }
        }, new JSONArray(), "调研这个主题", true, workflow);
        check(turns.get() == 7 && workflow.done(), "text response ended research early");
        check(visible.size() == 1 && visible.get(0).contains("研究结论"), "intermediate plain response shown as final");
        check(snapshots.get() >= 7, "progress was not persisted");

        ResearchState stalled = new ResearchState("stalled"); AtomicInteger noTools = new AtomicInteger();
        new AgentEngine().run((messages, tools) -> { noTools.incrementAndGet(); return new JSONObject().put("content", "普通回答"); }, writer,
                new AgentEngine.Observer() {
                    public void status(String text) {} public void message(String role, String text) {} public void checkpoint(JSONArray history) {} public boolean cancelled() { return false; }
                }, new JSONArray(), "research", true, stalled);
        check(noTools.get() == 3 && !stalled.done() && stalled.snapshot().getString("phase").equals("paused"), "unsupported model falsely completed or looped forever");
        return checks;
    }
}
