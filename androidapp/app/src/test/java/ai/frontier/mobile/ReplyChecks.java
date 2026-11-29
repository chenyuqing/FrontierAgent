package ai.frontier.mobile;

import org.json.JSONArray;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;

/** Run the same wire fixtures with both desktop and Android's actual JSON runtime. */
public final class ReplyChecks {
    private static int checks;
    private static void require(boolean condition, String message) {
        checks++; if (!condition) throw new AssertionError(message);
    }
    private static JSONObject decode(JSONObject message) throws Exception {
        return ModelClient.decodeResponse(new JSONObject().put("choices", new JSONArray().put(
                new JSONObject().put("message", message).put("finish_reason", "stop"))).toString());
    }
    private static void rejects(JSONObject message) throws Exception {
        try { decode(message); throw new AssertionError("empty or invalid answer accepted"); }
        catch (java.io.IOException expected) { checks++; }
    }
    public static int run() throws Exception {
        checks = 0;
        AtomicInteger requests = new AtomicInteger();
        List<String> visible = new ArrayList<>();
        List<JSONArray> checkpoints = new ArrayList<>();
        new AgentEngine().run((messages, tools) -> requests.getAndIncrement() == 0
                ? new JSONObject("{\"content\":null,\"tool_calls\":[{\"id\":\"search-1\",\"type\":\"function\",\"function\":{\"name\":\"web_search\",\"arguments\":\"{\\\"query\\\":\\\"example domains\\\"}\"}}]}")
                : new JSONObject("{\"content\":\"找到来源，已完成总结。\"}"),
                (name, args) -> "{\"title\":\"Example Domains\",\"text\":\"example.com\"}",
                new AgentEngine.Observer() {
                    public void status(String value) {}
                    public void message(String role, String value) { visible.add(value); }
                    public void checkpoint(JSONArray history) throws Exception { checkpoints.add(new JSONArray(history.toString())); }
                    public boolean cancelled() { return false; }
                }, new JSONArray(), "联网查找并总结", true);
        require(visible.equals(java.util.Collections.singletonList("找到来源，已完成总结。")), "Tool-only content leaked into chat: " + visible);
        JSONArray history = checkpoints.get(checkpoints.size() - 1);
        require(history.getJSONObject(1).isNull("content"), "tool message must preserve JSON null");
        require(requests.get() == 2, "search must continue to final answer");
        JSONObject toolOnly = history.getJSONObject(1);
        require(decode(toolOnly).isNull("content"), "wire null remains null");
        require(ModelClient.contentText(decode(new JSONObject().put("content", "null"))).equals("null"), "literal null answer retained");
        require(ModelClient.contentText(decode(new JSONObject().put("content", new JSONArray()
                .put(new JSONObject().put("type", "text").put("text", "第一段"))
                .put(new JSONObject().put("type", "text").put("text", "第二段"))))).equals("第一段第二段"), "text blocks normalized");
        rejects(new JSONObject().put("content", JSONObject.NULL));
        rejects(new JSONObject().put("content", JSONObject.NULL).put("tool_calls", new JSONArray()));
        rejects(new JSONObject().put("reasoning_content", "thinking only"));
        rejects(new JSONObject().put("content", " "));
        rejects(new JSONObject().put("content", 42));
        rejects(new JSONObject().put("content", new JSONObject().put("text", "incompatible")));
        rejects(new JSONObject().put("content", "ok").put("tool_calls", "bad format"));
        JSONObject oldHistory = new JSONObject(toolOnly.toString()).put("content", "null");
        JSONObject oldSession = new JSONObject().put("history", new JSONArray().put(oldHistory)
                .put(new JSONObject().put("role", "assistant").put("content", "null")))
                .put("messages", new JSONArray().put(new JSONObject().put("role", "assistant").put("content", "null"))
                        .put(new JSONObject().put("role", "activity").put("content", "已搜索"))
                        .put(new JSONObject().put("role", "assistant").put("content", "null")));
        AgentEngine.repairLegacySession(oldSession);
        require(oldHistory.isNull("content"), "legacy tool null normalized");
        require(oldSession.getJSONArray("messages").length() == 2, "only legacy tool bubble removed");
        require("null".equals(oldSession.getJSONArray("messages").getJSONObject(1).getString("content")), "literal final null answer not removed");
        AtomicInteger toolTurns = new AtomicInteger();
        List<Boolean> successes = new ArrayList<>();
        new AgentEngine().run((messages, tools) -> {
            if (toolTurns.getAndIncrement() == 0) return new JSONObject(toolOnly.toString()).put("reasoning_content", "private reasoning");
            require(messages.getJSONObject(2).getString("reasoning_content").equals("private reasoning"), "reasoning metadata kept for provider");
            require(messages.getJSONObject(3).getString("content").contains("工具未完成"), "null tool result becomes useful error");
            return new JSONObject().put("content", "请检查网络");
        }, (name, args) -> null, new AgentEngine.Observer() {
            public void status(String value) {}
            public void message(String role, String value) { require(!value.equals("null"), "no null bubble on failure"); }
            public void checkpoint(JSONArray values) {}
            public boolean cancelled() { return false; }
            public void toolResult(String name, JSONObject args, String result, boolean success) { successes.add(success); }
        }, new JSONArray(), "search", true);
        require(successes.equals(java.util.Collections.singletonList(false)), "tool failure reported to UI");
        JSONArray tools = new JSONArray().put(new JSONObject().put("function", new JSONObject().put("name", "read_file")));
        JSONObject codex = CodexReply.parse("{\"content\":\"\",\"tool_calls\":[{\"name\":\"read_file\",\"arguments_json\":\"{\\\"path\\\":\\\"inputs/a.txt\\\"}\"}]}", tools);
        require(ModelClient.contentText(codex).isEmpty(), "CLI tool request has no null text");
        require(codex.getJSONArray("tool_calls").getJSONObject(0).getJSONObject("function").getString("name").equals("read_file"), "CLI call normalized");
        require(ModelClient.contentText(CodexReply.parse("{\"content\":\"完成\",\"tool_calls\":[]}", tools)).equals("完成"), "CLI final response");
        String event = new JSONObject().put("type", "item.completed").put("item", new JSONObject().put("type", "agent_message").put("text", "structured-answer")).toString();
        require(CodexReply.finalEvent("warning\n" + event + "\n{\"type\":\"turn.completed\"}\n").equals("structured-answer"), "CLI JSONL final message");
        try { CodexReply.finalEvent(event); throw new AssertionError("interrupted CLI turn accepted"); }
        catch (java.io.IOException expected) { checks++; }
        for (String raw : new String[]{"{\"content\":null,\"tool_calls\":[]}", "{\"content\":\"\",\"tool_calls\":[]}",
                "{\"content\":\"\",\"tool_calls\":[{\"name\":\"shell\",\"arguments_json\":\"{}\"}]}",
                "{\"content\":\"\",\"tool_calls\":[{\"name\":\"read_file\",\"arguments_json\":\"[]\"}]}"}) {
            try { CodexReply.parse(raw, tools); throw new AssertionError("invalid CLI output accepted"); }
            catch (java.io.IOException | org.json.JSONException expected) { checks++; }
        }
        return checks;
    }
}
