package ai.frontier.mobile;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;

/** Runnable without Android or a model account: tests actual loop/tool handoff. */
public final class CoreSmoke {
    private static int assertions;
    static void require(boolean condition, String message) {
        assertions++;
        if (!condition) throw new AssertionError(message);
    }
    interface Throwing { void run() throws Exception; }
    static void rejects(Throwing operation) throws Exception {
        try { operation.run(); throw new AssertionError("expected rejection"); }
        catch (java.io.IOException | IllegalArgumentException expected) { assertions++; }
    }
    static JSONObject toolReply(String id, String name, JSONObject args) throws Exception {
        return new JSONObject().put("content", JSONObject.NULL).put("tool_calls", new JSONArray()
                .put(new JSONObject().put("id", id).put("type", "function").put("function", new JSONObject()
                        .put("name", name).put("arguments", args.toString()))));
    }
    static final class Observer implements AgentEngine.Observer {
        JSONArray saved;
        List<String> messages = new ArrayList<>();
        boolean cancel;
        public void status(String status) {}
        public void message(String role, String text) { messages.add(text); }
        public void checkpoint(JSONArray history) throws Exception { saved = new JSONArray(history.toString()); }
        public boolean cancelled() { return cancel; }
    }
    public static void main(String[] args) throws Exception {
        InterruptionChecks.run();
        assertions += RecoveryChecks.run();
        assertions += ParityChecks.run();
        assertions += WebChatChecks.run();
        assertions += ExampleChecks.run();
        assertions += DeletionChecks.run();
        assertions += ReplyChecks.run();
        assertions += ResearchChecks.run();
        assertions += DocumentChecks.run();
        require(Endpoint.completions("https://api.example.com/v1/").equals("https://api.example.com/v1/chat/completions"), "base URL expansion");
        require(Endpoint.completions("https://api.example.com/v1/chat/completions").endsWith("v1/chat/completions"), "full URL stable");
        for (String invalid : new String[]{"http://api.example.com", "https://key@example.com/v1", "https://example.com/?key=secret", "file:///etc/passwd"}) rejects(() -> Endpoint.completions(invalid));
        for (String invalid : new String[]{"file:///etc/passwd", "http://example.com", "https://127.0.0.1", "https://localhost", "https://example.local"}) rejects(() -> Endpoint.web(invalid));
        require(FathomSearch.base("https://fathomsearch.xyz/").equals("https://fathomsearch.xyz"), "Fathom HTTPS root accepted");
        require(FathomSearch.searchPath("automatic", "golang", true).equals("/search?text=golang")
                && FathomSearch.searchPath("google", "golang", true).equals("/google/search?text=golang")
                && FathomSearch.searchPath("bing", "golang", true).equals("/bing/search?text=golang")
                && FathomSearch.searchPath("combined", "golang", true).equals("/mega/search?text=golang&engines=bing,google"), "Fathom test search matches documented paths");
        for (String invalid : new String[]{"http://search.example", "https://search.example/docs", "https://search.example/?key=x", "https://127.0.0.1"}) rejects(() -> FathomSearch.base(invalid));
        JSONObject searchFixture = new JSONObject().put("results", new JSONArray()
                .put(new JSONObject().put("title", "Source").put("url", "https://one.example/a").put("snippet", "search hint"))
                .put(new JSONObject().put("title", "Duplicate").put("url", "https://one.example/a#part"))
                .put(new JSONObject().put("title", "Local").put("url", "https://127.0.0.1/private")));
        require(FathomSearch.searchResult(searchFixture, "query").getJSONArray("results").length() == 1, "Fathom result filters unsafe sources and duplicates");
        require(FathomSearch.extractResult(new JSONObject().put("data", new JSONObject().put("title", "Source")
                .put("content", "Verified original source content. ".repeat(3)).put("url", "https://one.example/final")), "https://one.example/a").getString("url").equals("https://one.example/final"), "Fathom extraction accepted");
        rejects(() -> FathomSearch.extractResult(new JSONObject().put("content", "Access denied " + "blocked ".repeat(10)), "https://one.example/a"));
        File root = Files.createTempDirectory("fa-mobile-tests").toFile();
        Workspace workspace = new Workspace(root);
        String input = workspace.importText("notes.txt", "安卓独立任务".getBytes(java.nio.charset.StandardCharsets.UTF_8));
        require(workspace.read(input).equals("安卓独立任务"), "read imported Unicode");
        rejects(() -> workspace.write("inputs/notes.txt", "overwrite"));
        rejects(() -> workspace.write("outputs/../../escape.txt", "escape"));
        rejects(() -> workspace.read("/etc/passwd"));
        rejects(() -> workspace.write("outputs/huge.txt", "a".repeat(1_048_577)));
        File outside = Files.createTempDirectory("fa-mobile-outside").toFile();
        Files.createSymbolicLink(new File(root, "outputs/link").toPath(), outside.toPath());
        rejects(() -> workspace.write("outputs/link/escape.txt", "escape"));
        AtomicInteger calls = new AtomicInteger();
        Observer observer = new Observer();
        new AgentEngine().run((messages, tools) -> {
            int call = calls.getAndIncrement();
            if (call == 0) return toolReply("read", "read_file", new JSONObject().put("path", input));
            if (call == 1) {
                require(messages.getJSONObject(messages.length()-1).getString("content").equals("安卓独立任务"), "tool result returned to model");
                return toolReply("write", "write_file", new JSONObject().put("path", "outputs/answer.md").put("content", "# 完成\n手机独立运行。"));
            }
            return new JSONObject().put("content", "结果已保存在 outputs/answer.md");
        }, (name, parameters) -> switch (name) {
            case "read_file" -> workspace.read(parameters.getString("path"));
            case "write_file" -> workspace.write(parameters.getString("path"), parameters.getString("content"));
            default -> throw new IllegalArgumentException();
        }, observer, new JSONArray(), "阅读文件并生成摘要", true);
        require(calls.get() == 3, "multiple model and tool turns");
        require(workspace.read("outputs/answer.md").contains("手机独立运行"), "generated file exists");
        require(observer.saved.length() == 6, "complete conversation saved");
        rejects(() -> workspace.write("outputs/answer.md", "overwrite"));
        require(workspace.list().length() == 2, "file inventory");
        require(!AgentEngine.isAllowed("web_search", false), "research switch");
        require(!AgentEngine.isAllowed("bash", true), "no arbitrary process execution");
        AtomicInteger deniedModel = new AtomicInteger();
        Observer deniedObserver = new Observer();
        new AgentEngine().run((messages, tools) -> deniedModel.getAndIncrement() == 0
                        ? toolReply("denied", "web_search", new JSONObject().put("query", "ignored"))
                        : new JSONObject().put("content", "无法联网"),
                (name, parameters) -> { throw new AssertionError("disabled tool executed"); },
                deniedObserver, new JSONArray(), "question", false);
        require(deniedObserver.saved.getJSONObject(2).getString("content").contains("不可用"), "denial returned as tool result");
        Observer cancelled = new Observer();
        cancelled.cancel = true;
        try {
            new AgentEngine().run((m, t) -> { throw new AssertionError("model called after cancel"); },
                    (n, p) -> "", cancelled, new JSONArray(), "stop", true);
            throw new AssertionError("cancel ignored");
        } catch (InterruptedException expected) { assertions++; }
        require(ModelClient.readBounded(new java.io.ByteArrayInputStream("abc".getBytes()), 3).equals("abc"), "bounded response");
        rejects(() -> ModelClient.readBounded(new java.io.ByteArrayInputStream("abcd".getBytes()), 3));
        require(AgentEngine.safeError(new java.io.IOException("Bearer sk-secret-value")).contains("[已隐藏]"), "error redacts keys");
        assertions += NetworkChecks.run();
        System.out.println("PASS: " + assertions + " mobile core checks (loop, tools, storage, cancellation, endpoint boundaries, CLI protocol and tunnel)");
    }
}
