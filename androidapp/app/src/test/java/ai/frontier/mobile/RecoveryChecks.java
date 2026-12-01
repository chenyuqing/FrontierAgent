package ai.frontier.mobile;
import org.json.*;
import java.util.concurrent.atomic.AtomicInteger;

final class RecoveryChecks {
    static int run() throws Exception {
        AtomicInteger calls = new AtomicInteger(), delays = new AtomicInteger();
        CoreSmoke.Observer observer = new CoreSmoke.Observer();
        JSONObject reply = NetworkRecovery.complete((m,t) -> {
            if (calls.incrementAndGet() < 3) throw new java.net.SocketTimeoutException("fixture");
            return new JSONObject().put("content", "recovered");
        }, new JSONArray(), new JSONArray(), observer, ms -> delays.incrementAndGet());
        CoreSmoke.require(calls.get() == 3 && delays.get() == 60 && reply.getString("content").equals("recovered"), "bounded reconnect succeeds");
        CoreSmoke.require(!NetworkRecovery.recoverable(new javax.net.ssl.SSLHandshakeException("bad certificate")), "never retry TLS failure");
        CoreSmoke.require(!NetworkRecovery.recoverable(new java.io.IOException("HTTP 401")), "never retry authentication/protocol failure");
        calls.set(0);
        CoreSmoke.rejects(() -> NetworkRecovery.complete((m,t) -> { calls.incrementAndGet(); throw new java.net.ConnectException("offline"); }, new JSONArray(), new JSONArray(), observer, ms -> {}));
        CoreSmoke.require(calls.get() == 3, "offline stops after two retries");
        calls.set(0); observer.cancel = false;
        try {
            NetworkRecovery.complete((m,t) -> { calls.incrementAndGet(); throw new java.net.SocketTimeoutException(); }, new JSONArray(), new JSONArray(), observer, ms -> observer.cancel = true);
            throw new AssertionError("cancel must stop retry");
        } catch (InterruptedException expected) { CoreSmoke.require(calls.get() == 1, "stop during backoff sends no further request"); }
        observer.cancel = false;
        AtomicInteger tools = new AtomicInteger(); calls.set(0);
        new AgentEngine().run((m,t) -> {
            int n = calls.incrementAndGet();
            if (n == 1) return CoreSmoke.toolReply("source", "list_files", new JSONObject());
            if (n == 2) throw new java.net.SocketTimeoutException("fixture transient");
            return new JSONObject().put("content", "complete");
        }, (n,a) -> { tools.incrementAndGet(); return "[]"; }, observer, new JSONArray(), "fixture", false);
        CoreSmoke.require(tools.get() == 1 && calls.get() == 3, "reconnect never repeats completed tool");
        JSONObject source = new JSONObject().put("url", "https://source.example/article").put("title", "source").put("text", "中文😀".repeat(18000));
        WebPages cache = new WebPages(); cache.put(source.getString("url"), source);
        StringBuilder rebuilt = new StringBuilder(); int offset = 0;
        while (true) {
            JSONObject page = WebPages.page(cache.get(source.getString("url")), offset);
            rebuilt.append(page.getString("text")); if (page.isNull("next_offset")) break; offset = page.getInt("next_offset");
        }
        CoreSmoke.require(rebuilt.toString().equals(source.getString("text")), "cached Unicode pagination preserves complete text");
        cache.invalidate(source.getString("url")); CoreSmoke.require(cache.get(source.getString("url")) == null, "retry invalidates source");
        CoreSmoke.rejects(() -> WebPages.page(source, -1));
        CoreSmoke.rejects(() -> WebPages.search(new JSONObject().put("challenge", true), "q", "Bing", false));
        CoreSmoke.rejects(() -> WebPages.search(new JSONObject().put("text", "links that are not results"), "q", "Bing", false));
        JSONObject search = WebPages.search(new JSONObject().put("url", "https://html.duckduckgo.com/html/").put("results", new JSONArray()
            .put(new JSONObject().put("url", "file:///secret")).put(new JSONObject().put("url", "https://source.example/page").put("title", "valid"))), "q", "DuckDuckGo", true);
        CoreSmoke.require(search.getBoolean("fallback") && search.getJSONArray("results").length() == 1 && search.getJSONArray("links").length() == 1, "fallback preserves only allowed results and legacy shape");
        for (int i = 0; i < 9; i++) cache.put("https://source.example/"+i, source);
        CoreSmoke.require(cache.get("https://source.example/0") == null && cache.get("https://source.example/8") != null, "cache bound evicts oldest");
        return 0; // CoreSmoke.require counts these assertions directly.
    }
}
