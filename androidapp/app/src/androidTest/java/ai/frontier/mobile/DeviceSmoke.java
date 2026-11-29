package ai.frontier.mobile;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.os.Bundle;
import org.json.JSONObject;
import org.json.JSONArray;
import android.text.Spanned;
import android.text.style.StyleSpan;
import android.text.style.TypefaceSpan;
import android.text.style.URLSpan;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.io.File;

/** Separate test APK: real Android lifecycle, Keystore, files and HTTPS WebView. */
public final class DeviceSmoke extends Instrumentation {
    @Override public void onCreate(Bundle arguments) { super.onCreate(arguments); start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            int replyChecks = ReplyChecks.run();
            result.putInt("reply_checks", replyChecks);
            result.putInt("research_checks", ResearchChecks.run());
            result.putInt("document_checks", DocumentChecks.run());
            if (!CodexCliClient.tomlString("https://example.org/v1").equals("\"https://example.org/v1\"")) throw new AssertionError("Android CLI TOML URL escaping");
            Intent intent = new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            Activity activity = startActivitySync(intent);
            waitForIdleSync();
            AgentApp app = (AgentApp) activity.getApplication();
            app.settings.save("https://example.invalid/v1", "test-model", "synthetic-device-test-key");
            if (!app.settings.key().equals("synthetic-device-test-key")) throw new AssertionError("Keystore round trip");
            String ciphertext = getTargetContext().getSharedPreferences("connection", 0).getString("encrypted_key", "");
            if (ciphertext.contains("synthetic-device-test-key")) throw new AssertionError("plaintext key");
            app.settings.clear();
            app.newSession();
            String path = app.workspace().importText("device.txt", "安卓测试资料".getBytes(StandardCharsets.UTF_8));
            if (!app.workspace().read(path).equals("安卓测试资料")) throw new AssertionError("file read");
            app.workspace().write("outputs/device-check.md", "# 安卓验收\n文件在手机本地生成。");
            if (app.workspace().list().length() != 2) throw new AssertionError("file list");
            if (app.browser == null) throw new AssertionError("WebView missing");
            progress("Reading IANA source");
            JSONObject page = new JSONObject(app.browser.read("https://www.iana.org/help/example-domains"));
            if (!page.getString("title").contains("Example Domains")) throw new AssertionError("source title");
            if (!page.getString("text").contains("example.com")) throw new AssertionError("source body");
            progress("Switching to example.org");
            JSONObject nextPage = new JSONObject(app.browser.read("https://example.org/"));
            if (!nextPage.getString("url").startsWith("https://example.org") || !nextPage.getString("title").contains("Example Domain"))
                throw new AssertionError("navigation returned previous page content");
            progress("Switching back to IANA");
            JSONObject returned = new JSONObject(app.browser.read("https://www.iana.org/help/example-domains"));
            if (!returned.getString("url").contains("iana.org/help/example-domains")) throw new AssertionError("sequential navigation lost target");
            progress("Reading long RFC source");
            JSONObject longPage = new JSONObject(app.browser.read("https://www.ietf.org/rfc/rfc6761.txt"));
            if (longPage.isNull("next_offset")) throw new AssertionError("long source did not expose continuation");
            int next = longPage.getInt("next_offset");
            progress("Reading next RFC segment");
            JSONObject nextPart = new JSONObject(app.browser.read("https://www.ietf.org/rfc/rfc6761.txt", next));
            if (nextPart.getInt("text_start") != next || nextPart.getString("text").equals(longPage.getString("text")))
                throw new AssertionError("long source continuation repeated the first page");
            AtomicInteger turns = new AtomicInteger();
            String answer = "## 联网研究结果\n\n已读取 **IANA 官方来源**，示例域名用于文档说明。\n\n"
                    + "- 来源已核对\n- 可以保存为 `Markdown`\n\n"
                    + "### 对照表\n\n| 项目 | 结果 |\n| --- | --- |\n| 搜索 | 已完成 |\n| 网页读取 | 已完成 |\n\n"
                    + "```text\nexample.com\nexample.org\n```\n\n[查看官方来源](https://www.iana.org/help/example-domains)\n\n"
                    + "> 这是工具流程验收示例，模型回复使用固定测试数据。";
            app.message("user", "搜索并阅读示例域名的官方说明，再整理结果。");
            new AgentEngine().run((messages, tools) -> {
                int turn = turns.getAndIncrement();
                JSONObject reply;
                if (turn == 0) reply = toolReply("search", "web_search", "query", "IANA example domains");
                else if (turn == 1) {
                    JSONObject search = new JSONObject(messages.getJSONObject(messages.length() - 1).getString("content"));
                    if (!search.getString("url").contains("bing.com")) throw new AssertionError("real search page missing");
                    if (search.getString("text").trim().isEmpty()) throw new AssertionError("empty search text");
                    result.putString("search_title", search.getString("title"));
                    reply = toolReply("open", "web_open", "url", "https://www.iana.org/help/example-domains");
                } else {
                    if (!messages.getJSONObject(messages.length() - 1).getString("content").contains("Example Domains")) throw new AssertionError("web result not returned to model");
                    reply = new JSONObject().put("content", answer);
                }
                return ModelClient.decodeResponse(new JSONObject().put("choices", new JSONArray().put(
                        new JSONObject().put("message", reply).put("finish_reason", turn < 2 ? "tool_calls" : "stop"))).toString());
            }, (name, args) -> name.equals("web_search") ? app.browser.search(args.getString("query")) : app.browser.read(args.getString("url")),
                    new AgentEngine.Observer() {
                        public void status(String value) {}
                        public void message(String role, String value) { app.message(role, value); }
                        public void checkpoint(JSONArray history) {}
                        public boolean cancelled() { return false; }
                        public void toolResult(String name, JSONObject args, String value, boolean success) {
                            if (!success) throw new AssertionError("real web tool failed: " + value);
                            app.toolMessage(name, args, value, success);
                        }
                    }, new JSONArray(), "联网研究", true);
            JSONArray visible = app.snapshot().getJSONArray("messages");
            if (visible.length() != 4 || turns.get() != 3) throw new AssertionError("unexpected research transcript");
            if (!visible.getJSONObject(1).getString("role").equals("tool")) throw new AssertionError("missing search status");
            if (!visible.getJSONObject(2).getString("detail").contains("Example Domains")) throw new AssertionError("missing source preview");
            for (int i = 0; i < visible.length(); i++) if (visible.getJSONObject(i).getString("content").equals("null")) throw new AssertionError("null bubble in app session");
            runOnMainSync(() -> {
                Spanned formatted = MarkdownView.inline("**重点**、*斜体*、`code`、[来源](https://example.com)");
                if (!formatted.toString().equals("重点、斜体、code、来源")) throw new AssertionError("inline markers visible");
                if (formatted.getSpans(0, formatted.length(), StyleSpan.class).length != 2) throw new AssertionError("bold/italic missing");
                if (formatted.getSpans(0, formatted.length(), TypefaceSpan.class).length != 1) throw new AssertionError("inline code missing");
                if (formatted.getSpans(0, formatted.length(), URLSpan.class).length != 1) throw new AssertionError("source link missing");
                AtomicInteger citationClicks = new AtomicInteger();
                Spanned citations = MarkdownView.inline("证据 [S1] 与 `示例 [S2]`", id -> { if (id.equals("S1")) citationClicks.incrementAndGet(); });
                android.text.style.ClickableSpan[] spans = citations.getSpans(0, citations.length(), android.text.style.ClickableSpan.class);
                if (spans.length != 1) throw new AssertionError("citation or code span incorrectly linked");
                spans[0].onClick(activity.getWindow().getDecorView());
                if (citationClicks.get() != 1) throw new AssertionError("citation callback not invoked");
                Spanned unsafe = MarkdownView.inline("[link](javascript:alert(1))");
                if (unsafe.getSpans(0, unsafe.length(), URLSpan.class).length != 0) throw new AssertionError("unsafe link activated");
            });
            waitForIdleSync();
            app.toolMessage("web_search", new JSONObject().put("query", "模拟网络失败"),
                    "工具未完成：域名解析失败，请检查模拟器或手机网络（WebView -2）", false);
            JSONObject failure = app.snapshot().getJSONArray("messages").getJSONObject(4);
            if (failure.getBoolean("success") || !failure.getString("detail").contains("域名解析失败")) throw new AssertionError("tool failure not visible");
            researchResume(app);
            result.putString("stream", "PASS: Android activity, encrypted settings, local file IO, live search/open tool loop, null regression, Markdown rendering and research cancellation/reload/resume\n");
            result.putString("source_title", page.getString("title"));
            result.putString("source_url", page.getString("url"));
            finish(Activity.RESULT_OK, result);
        } catch (Throwable e) {
            result.putString("stream", "FAIL: " + e.getClass().getSimpleName() + ": " + e.getMessage() + "\n");
            finish(Activity.RESULT_CANCELED, result);
        }
    }

    private void progress(String text) { Bundle state = new Bundle(); state.putString("progress", text); sendStatus(3, state); }

    private static void researchResume(AgentApp app) throws Exception {
        app.newSession(); app.setMode(2);
        CountDownLatch waiting = new CountDownLatch(1), released = new CountDownLatch(1);
        AtomicInteger turns = new AtomicInteger();
        app.start("调研取消恢复测试主题", new CancellableModel() {
            public JSONObject chat(JSONArray messages, JSONArray tools) throws Exception {
                if (turns.getAndIncrement() == 0) return new JSONObject().put("content", JSONObject.NULL)
                        .put("tool_calls", new JSONArray().put(new JSONObject().put("id", "plan-resume").put("type", "function")
                                .put("function", new JSONObject().put("name", "research_plan").put("arguments", new JSONObject()
                                        .put("questions", new JSONArray().put("已有研究问题如何保留？")).toString()))));
                waiting.countDown(); released.await(15, TimeUnit.SECONDS); throw new InterruptedException();
            }
            public void cancel() { released.countDown(); }
        });
        if (!waiting.await(10, TimeUnit.SECONDS)) { app.cancel(); throw new AssertionError("research never reached cancellable model wait"); }
        app.cancel(); awaitIdle(app);
        JSONObject stopped = app.snapshot().getJSONObject("research_state");
        if (!stopped.getString("phase").equals("paused") || stopped.getJSONArray("questions").length() != 1)
            throw new AssertionError("cancellation lost plan or was marked complete");
        File saved = new File(app.getFilesDir(), "sessions/" + app.snapshot().getString("id") + ".json");
        app.newSession(); app.load(saved);
        if (app.mode() != 2 || !app.snapshot().getJSONObject("research_state").getString("id").equals(stopped.getString("id")))
            throw new AssertionError("session reload lost research identity or mode");
        AtomicInteger resumed = new AtomicInteger();
        app.start("继续", new CancellableModel() {
            public JSONObject chat(JSONArray messages, JSONArray tools) throws Exception {
                if (!messages.toString().contains("已有研究问题如何保留") || !messages.toString().contains("调研取消恢复测试主题"))
                    throw new AssertionError("resumed model did not receive prior goal and plan");
                resumed.incrementAndGet(); return new JSONObject().put("content", "此模型暂不调用工具");
            }
            public void cancel() {}
        });
        awaitIdle(app);
        if (resumed.get() != 3 || !app.snapshot().getJSONObject("research_state").getString("id").equals(stopped.getString("id")))
            throw new AssertionError("continuation created a fresh research task");
        String large = "完整报告正文。".repeat(4000);
        app.workspace().write("outputs/long-report.md", large);
        if (!app.workspace().readAll("outputs/long-report.md").equals(large) || app.workspace().read("outputs/long-report.md").length() >= large.length())
            throw new AssertionError("full preview or bounded model file read failed");
    }

    private static void awaitIdle(AgentApp app) throws Exception {
        long deadline = System.currentTimeMillis() + 10000;
        while (app.busy() && System.currentTimeMillis() < deadline) Thread.sleep(50);
        if (app.busy()) { app.cancel(); throw new AssertionError("app did not stop"); }
    }

    private static JSONObject toolReply(String id, String name, String arg, String value) throws Exception {
        return new JSONObject().put("content", JSONObject.NULL).put("tool_calls", new JSONArray().put(
                new JSONObject().put("id", id).put("type", "function").put("function", new JSONObject()
                        .put("name", name).put("arguments", new JSONObject().put(arg, value).toString()))));
    }
}
