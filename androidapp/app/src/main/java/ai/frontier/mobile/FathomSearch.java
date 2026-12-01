package ai.frontier.mobile;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;

/** Small REST client for the user's optional Fathom search account. */
public final class FathomSearch {
    private final String endpoint, key, engine;
    interface Connections { HttpURLConnection open(URL url) throws java.io.IOException; }
    private final Connections connections;
    private volatile HttpURLConnection active;
    public FathomSearch(String endpoint, String key, String engine) {
        this(endpoint, key, engine, url -> (HttpURLConnection) url.openConnection());
    }
    FathomSearch(String endpoint, String key, String engine, Connections connections) {
        this.endpoint = base(endpoint); this.key = key.trim(); this.engine = engine;
        this.connections = connections;
        if (this.key.isEmpty() || this.key.length() > 2048 || this.key.chars().anyMatch(Character::isISOControl)) throw new IllegalArgumentException("请填写有效的 Fathom API Key");
    }
    public static String base(String value) {
        String clean = value.trim().replaceAll("/+$", "");
        String url = Endpoint.web(clean);
        try {
            java.net.URI uri = java.net.URI.create(url);
            String path = uri.getPath() == null ? "" : uri.getPath();
            if (path.endsWith("/docs") || path.endsWith("/search") || path.endsWith("/extract") || path.endsWith("/mcp") || path.endsWith("/me") || uri.getQuery() != null || uri.getFragment() != null)
                throw new IllegalArgumentException("搜索接口请填写 HTTPS 根地址，例如 https://fathomsearch.xyz");
        } catch (RuntimeException e) { throw new IllegalArgumentException("搜索接口请填写 HTTPS 根地址，例如 https://fathomsearch.xyz"); }
        return clean;
    }
    public JSONObject search(String query) throws Exception {
        return searchResult(get(searchPath(engine, query, false)), query.trim());
    }
    public JSONObject testSearch() throws Exception {
        return searchResult(get(searchPath(engine, "golang", true)), "golang");
    }
    static String searchPath(String engine, String query, boolean minimal) throws Exception {
        String text = query.trim();
        if (text.isEmpty() || text.length() > 500) throw new IllegalArgumentException("搜索词需为 1–500 字符");
        String path = switch (engine) {
            case "automatic" -> "/search";
            case "google" -> "/google/search";
            case "bing" -> "/bing/search";
            case "combined" -> "/mega/search";
            default -> throw new IllegalArgumentException("搜索引擎无效");
        };
        return path + "?text=" + enc(text) + (minimal ? "" : "&format=json&limit=8")
                + (engine.equals("combined") ? "&engines=bing,google" : "");
    }
    public static JSONObject searchResult(JSONObject raw, String query) throws Exception {
        JSONArray items = raw.optJSONArray("results");
        if (items == null && raw.optJSONObject("data") != null) items = raw.getJSONObject("data").optJSONArray("results");
        if (items == null) throw new java.io.IOException("Fathom 搜索返回格式不兼容：缺少 results 列表");
        JSONArray results = new JSONArray(); Set<String> seen = new HashSet<>();
        for (int i=0; i<items.length() && results.length()<8; i++) {
            JSONObject item = items.optJSONObject(i); if (item == null) continue;
            String url = item.optString("url", "");
            try { url = Endpoint.web(url); } catch (Exception ignored) { continue; }
            String identity = url.replaceFirst("#.*$", ""); if (!seen.add(identity)) continue;
            String snippet = item.optString("snippet", item.optString("description", ""));
            results.put(new JSONObject().put("url", url).put("title", item.optString("title", "").substring(0, Math.min(240, item.optString("title", "").length())))
                    .put("snippet", snippet.substring(0, Math.min(700, snippet.length()))));
        }
        if (results.length() == 0) throw new java.io.IOException("Fathom 未返回可读取的 HTTPS 结果，请换查询或引擎");
        return new JSONObject().put("query", query).put("provider", "Fathom").put("results", results).put("fallback", false).put("hint", "搜索片段只用于定位，不是正文证据，请 web_open 打开原始来源");
    }
    public static JSONObject extractResult(JSONObject raw, String target) throws Exception {
        String safe = Endpoint.web(target);
        JSONObject body = raw.optJSONObject("data") == null ? raw : raw.getJSONObject("data");
        String text = body.optString("content", body.optString("markdown", ""));
        String normalized = text.toLowerCase(java.util.Locale.ROOT);
        if (text.trim().length() < 40 || normalized.contains("access denied") || normalized.contains("just a moment") || normalized.contains("verify you are human"))
            throw new java.io.IOException("Fathom 没有返回可用正文，改用设备浏览器读取");
        String finalUrl = body.optString("final_url", body.optString("url", safe));
        finalUrl = Endpoint.web(finalUrl);
        return new JSONObject().put("url", finalUrl).put("requested_url", safe).put("title", body.optString("title", ""))
                .put("text", text.substring(0, Math.min(500000, text.length()))).put("provider", "Fathom Extract")
                .put("truncated", text.length() > 500000);
    }
    public JSONObject extract(String target) throws Exception {
        String safe = Endpoint.web(target);
        JSONObject raw = get("/extract?url=" + enc(safe) + "&format=json&cache=use");
        return extractResult(raw, safe);
    }
    private JSONObject get(String path) throws Exception {
        HttpURLConnection connection = connections.open(new URL(endpoint + path));
        active = connection;
        connection.setRequestMethod("GET"); connection.setConnectTimeout(15000); connection.setReadTimeout(60000); connection.setInstanceFollowRedirects(false);
        connection.setRequestProperty("Accept", "application/json"); connection.setRequestProperty("X-API-KEY", key);
        try {
            int status = connection.getResponseCode();
            if (status < 200 || status >= 300) {
                String reason = switch (status) {
                    case 401 -> "API Key 无效，请检查搜索设置";
                    case 403 -> "请求被服务拒绝，请检查 Key 权限或联系 Fathom 排查访问限制";
                    case 429 -> "接口限流、配额或余额不足";
                    case 502 -> "上游搜索引擎或页面解析失败";
                    case 503 -> "搜索服务暂不可用";
                    case 504 -> "服务端等待搜索或正文提取超时，可换搜索引擎或稍后重试";
                    default -> "搜索服务请求失败";
                };
                throw new java.io.IOException("Fathom：" + reason + "（HTTP " + status + "）");
            }
            try (InputStream input = connection.getInputStream(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[8192]; int count;
                while ((count = input.read(buffer)) >= 0) { if (out.size() + count > 2_097_152) throw new java.io.IOException("Fathom 响应超过大小限制"); out.write(buffer, 0, count); }
                JSONObject result = new JSONObject(out.toString(StandardCharsets.UTF_8));
                if (result.has("error") && !result.isNull("error") && !result.optString("error").isEmpty()) throw new java.io.IOException("Fathom 返回服务错误");
                return result;
            }
        } finally { if (active == connection) active = null; connection.disconnect(); }
    }
    public void cancel() { HttpURLConnection connection = active; if (connection != null) connection.disconnect(); }
    private static String enc(String value) throws Exception { return URLEncoder.encode(value, "UTF-8"); }
}
