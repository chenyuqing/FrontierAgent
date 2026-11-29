package ai.frontier.mobile;

import org.json.*;
import java.nio.file.Files;
import java.nio.charset.StandardCharsets;
import java.io.IOException;
import java.util.*;
import java.util.concurrent.atomic.AtomicInteger;

/** Long imported documents, bounded search, scope enforcement and revision continuity. */
public final class DocumentChecks {
    private static int checks;
    private static void check(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }
    private interface Action { void run() throws Exception; }
    private static void rejects(Action action) throws Exception {
        try { action.run(); throw new AssertionError("invalid document operation accepted"); }
        catch (IOException expected) { checks++; }
    }
    private static JSONObject args(String... fields) throws Exception {
        JSONObject o = new JSONObject(); for (int i = 0; i < fields.length; i += 2) o.put(fields[i], fields[i + 1]); return o;
    }
    private static JSONObject evidence(String q, String s, String quote) throws Exception {
        return args("question_id", q, "source_id", s, "quote", quote, "finding", quote);
    }
    private static JSONObject call(String name, JSONObject args) throws Exception {
        return new JSONObject().put("content", JSONObject.NULL).put("tool_calls", new JSONArray().put(new JSONObject()
                .put("id", UUID.randomUUID().toString()).put("type", "function")
                .put("function", new JSONObject().put("name", name).put("arguments", args.toString()))));
    }
    public static int run() throws Exception {
        checks = 0;
        Workspace files = new Workspace(Files.createTempDirectory("fa-document-checks").toFile());
        String quote = "项目试点只面向已报名的团队，数据保存三十天。";
        String second = "正式开放日期尚未确定，需要另行确认。";
        String text = "前言\n".repeat(9000) + "\n关键条款：" + quote + "\n" + second;
        String path = files.importText("长篇资料.txt", text.getBytes(StandardCharsets.UTF_8));
        JSONObject first = files.readPage(path, 0), last = files.readPage(path, 24000);
        check(!first.isNull("next_offset") && last.getString("text").contains(quote), "long document tail unreadable");
        StringBuilder all = new StringBuilder(); int offset = 0;
        while (true) { JSONObject page = files.readPage(path, offset); all.append(page.getString("text")); if (page.isNull("next_offset")) break; offset = page.getInt("next_offset"); }
        check(all.toString().equals(text), "pagination lost or repeated text");
        String emojiPath = files.importText("emoji.txt", ("a".repeat(15999) + "😀end").getBytes(StandardCharsets.UTF_8));
        JSONObject emoji = files.readPage(emojiPath, 0);
        check(emoji.getInt("next_offset") == 15999 && files.readPage(emojiPath, 16000).getString("text").startsWith("😀"), "surrogate split");
        String escaped = files.importText("escaped.txt", "\"\\\n\t".repeat(6000).getBytes(StandardCharsets.UTF_8));
        JSONObject escapedPage = files.readPage(escaped, 0);
        check(escapedPage.toString().length() <= 22000 && !escapedPage.isNull("next_offset"), "escaped JSON exceeds model tool limit");
        rejects(() -> files.readPage(path, -1)); rejects(() -> files.readPage(path, text.length() + 1));
        JSONObject found = files.search("关键条款", "", 0).getJSONArray("matches").getJSONObject(0);
        check(found.getString("path").equals(path) && found.getInt("match_offset") > 24000, "file keyword failed beyond old cutoff");
        JSONObject located = files.readPage(path, found.getInt("read_offset"));
        check(located.getString("text").contains(quote), "search offset does not locate body");
        files.write("outputs/self.md", "关键条款 generated conclusion");
        check(files.search("关键条款", "", 0).getJSONArray("matches").length() == 1, "default search included generated reports");
        String repeated = files.importText("hits.txt", "Needle \n".repeat(12).getBytes(StandardCharsets.UTF_8));
        JSONObject hits = files.search("needle", repeated, 0), rest = files.search("needle", repeated, hits.getInt("next_offset"));
        check(hits.getJSONArray("matches").length() == 8 && rest.getJSONArray("matches").length() == 4 && rest.isNull("next_offset"), "search page cap or case folding");
        check(files.search(".*", repeated, 0).getJSONArray("matches").length() == 0, "query interpreted as regex");
        rejects(() -> files.search("x", "../../etc/passwd", 0)); rejects(() -> files.search(" ", "", 0));
        check(files.search("不存在", "", 0).getJSONArray("matches").length() == 0, "empty search mismatch");

        ResearchState state = new ResearchState("分析导入的试点说明", "documents");
        AgentEngine.Tools tools = (name, a) -> switch (name) {
            case "list_files" -> files.list().toString();
            case "search_files" -> files.search(a.getString("query"), a.optString("path"), a.optInt("offset")).toString();
            case "read_file" -> files.readPage(a.getString("path"), a.optInt("offset")).toString();
            case "write_file" -> files.write(a.getString("path"), a.getString("content"));
            default -> throw new AssertionError("unexpected web or unknown tool " + name);
        };
        JSONObject plan = new JSONObject().put("questions", new JSONArray().put("适用对象与资料保存期？"));
        JSONObject review = args("status", "ready", "assessment", "逐项核对导入说明原文；这是单份材料内部核对，不构成外部证实。", "limitations", "仅分析导入材料，尚未联网核实其有效性。");
        state.execute("research_plan", plan, tools);
        ResearchState initial = state;
        rejects(() -> initial.beforeRead("web_search", args("query", "must not search")));
        rejects(() -> initial.execute("review_research", review, tools));
        JSONObject search = args("query", "关键条款"); state.beforeRead("search_files", search);
        state.observe("search_files", search, tools.execute("search_files", search), true);
        check(state.dashboard().contains("1 次资料检索"), "document search missing from dashboard");
        check(state.snapshot().getJSONArray("sources").length() == 0, "search snippets used as evidence");
        JSONObject read = args("path", path).put("offset", found.getInt("read_offset"));
        state.beforeRead("read_file", read); state.observe("read_file", read, tools.execute("read_file", read), true);
        check(state.snapshot().getJSONArray("sources").getJSONObject(0).getInt("text_start") > 24000, "file source offset lost");
        state.execute("record_evidence", evidence("Q1", "S1", quote), tools);
        state.execute("review_research", review, tools);
        state.execute("finalize_answer", args("content", "# 导入资料分析\n\n试点对象及保存周期如说明所列。[S1]"), tools);
        String original = state.snapshot().getString("report_path"), originalContent = files.readAll(original);
        check(state.done() && state.report().contains("未进行外部联网核实"), "document report pretends externally verified");
        state = new ResearchState(state.snapshot()); state.continueWith("请补充正式开放时间");
        check(!state.done() && state.snapshot().getJSONArray("sources").length() == 1 && state.snapshot().getJSONArray("notes").length() == 1, "continuation dropped evidence");
        check(state.snapshot().getJSONArray("revisions").getJSONObject(0).getString("report_path").equals(original), "revision archive missing");
        ResearchState continued = state;
        rejects(() -> continued.execute("finalize_answer", args("content", "旧证据直接提交 [S1]"), tools));
        state.execute("extend_research", new JSONObject().put("questions", new JSONArray().put("正式开放日期？")), tools);
        rejects(() -> continued.execute("review_research", review, tools));
        state.execute("record_evidence", evidence("Q2", "S1", second), tools);
        state.execute("review_research", review, tools);
        state.execute("finalize_answer", args("content", "# 更新后的资料分析\n\n试点对象与保存期见原文。[S1]\n\n正式开放日期仍待确认。[S1]"), tools);
        check(new JSONObject(files.readAll(state.snapshot().getString("evidence_path"))).getString("completed_at")
                .equals(state.snapshot().getString("completed_at")), "evidence completion time differs from revision");
        check(files.readAll(original).equals(originalContent), "old report overwritten");
        check(state.snapshot().getString("report_path").endsWith("-r2.md") && state.snapshot().getString("evidence_path").endsWith("-r2-sources.json"), "revision files not paired");
        rejects(() -> continued.execute("extend_research", new JSONObject().put("questions", new JSONArray().put("正式开放日期？")), tools));
        check(state.snapshot().getJSONArray("questions").length() == 2, "invalid extension mutated plan");

        ResearchState generated = new ResearchState("不得使用自写报告作为资料", "documents"); generated.execute("research_plan", plan, tools);
        JSONObject outputRead = args("path", "outputs/self.md"); generated.beforeRead("read_file", outputRead);
        generated.observe("read_file", outputRead, tools.execute("read_file", outputRead), true);
        generated.execute("record_evidence", evidence("Q1", "S1", "generated conclusion"), tools);
        rejects(() -> generated.execute("review_research", review, tools));
        ResearchState paused = new ResearchState(continued.snapshot()); paused.pause("stopped");
        paused.continueWith("请补充新限制"); paused.execute("review_research", review, tools); paused.pause("before finalization");
        paused.continueWith("修改要求后继续");
        rejects(() -> paused.execute("finalize_answer", args("content", "未经重新核查的内容 [S1]"), tools));

        ResearchState loop = new ResearchState("真实引擎导入资料流程", "documents");
        List<JSONObject> replies = Arrays.asList(call("web_search", args("query", "disallowed")), call("research_plan", plan),
                call("search_files", search), call("read_file", read), call("record_evidence", evidence("Q1", "S1", quote)),
                call("review_research", review), call("finalize_answer", args("content", "# 资料分析\n\n项目对象及资料保存期以导入说明为准。[S1]")));
        AtomicInteger turn = new AtomicInteger();
        new AgentEngine().run((messages, schemas) -> {
            check(!schemas.toString().contains("web_search") && schemas.toString().contains("search_files"), "document scope exposed web tools");
            if (turn.get() == 1) check(messages.getJSONObject(messages.length() - 1).getString("content").contains("不可用"), "unsolicited web call not denied");
            return replies.get(turn.getAndIncrement());
        }, tools, new AgentEngine.Observer() {
            public void status(String s) {} public void message(String r, String s) {} public void checkpoint(JSONArray h) {}
            public boolean cancelled() { return false; }
        }, new JSONArray(), "研究导入说明", true, loop);
        check(loop.done() && turn.get() == 7, "document loop did not finish");
        return checks;
    }
}
