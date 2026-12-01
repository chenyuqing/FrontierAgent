package ai.frontier.mobile;

import java.io.IOException;
import java.util.LinkedHashMap;
import org.json.JSONArray;
import org.json.JSONObject;

/** Bounded source snapshots make offsets stable while reading subsequent pages. */
final class WebPages {
    private record Entry(JSONObject page, long time) {}
    private final LinkedHashMap<String, Entry> pages = new LinkedHashMap<>();
    synchronized JSONObject get(String url) {
        Entry entry = pages.get(key(url));
        return entry != null && System.nanoTime() - entry.time < 600_000_000_000L ? entry.page : null;
    }
    synchronized void invalidate(String url) { pages.remove(key(url)); }
    synchronized void put(String url, JSONObject page) {
        pages.remove(key(url));
        if (pages.size() >= 8) pages.remove(pages.keySet().iterator().next());
        pages.put(key(url), new Entry(page, System.nanoTime()));
    }
    private static String key(String url) { return url.replaceFirst("#.*$", ""); }
    static JSONObject search(JSONObject page, String query, String provider, boolean fallback) throws Exception {
        if (page.optBoolean("challenge")) throw new IOException("搜索入口需要验证");
        JSONArray raw = page.optJSONArray("results"), results = new JSONArray(), links = new JSONArray();
        StringBuilder snippets = new StringBuilder();
        if (raw != null) for (int i = 0; i < raw.length(); i++) {
            JSONObject item = raw.optJSONObject(i); if (item == null) continue;
            try { Endpoint.web(item.optString("url")); } catch (Exception e) { continue; }
            results.put(item); links.put(new JSONObject().put("url", item.getString("url")).put("text", item.optString("title")));
            snippets.append(item.optString("title")).append('\n').append(item.optString("snippet")).append('\n');
        }
        if (results.length() == 0) throw new IOException("没有可读取的搜索结果");
        return new JSONObject().put("query", query).put("provider", provider).put("fallback", fallback)
                .put("title", query).put("url", page.optString("url")).put("text", snippets.toString())
                .put("results", results).put("links", links).put("hint", "搜索片段不是证据，请 web_open 打开原始来源");
    }
    static JSONObject page(JSONObject source, int offset) throws Exception {
        String body = source.getString("text");
        if (offset < 0 || offset > body.length()) throw new IOException("正文位置超出范围，请使用 next_offset");
        if (offset > 0 && offset < body.length() && Character.isLowSurrogate(body.charAt(offset))) offset--;
        int end = Math.min(body.length(), offset + 16_000);
        while (true) {
            if (end > offset && end < body.length() && Character.isHighSurrogate(body.charAt(end - 1))) end--;
            JSONObject page = new JSONObject().put("url", source.getString("url")).put("title", source.optString("title"))
                    .put("text", body.substring(offset, end)).put("text_start", offset).put("total_chars", body.length())
                    .put("next_offset", end < body.length() ? end : JSONObject.NULL);
            if (page.toString().length() <= 22_000 || end <= offset + 1) return page;
            end = offset + (end - offset) * 3 / 4;
        }
    }
}
