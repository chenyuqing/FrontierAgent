package ai.frontier.mobile;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.TreeMap;
import java.util.function.Consumer;
import org.json.*;

/** Parse complete SSE events. Only visible text is exposed before the provider finishes. */
final class StreamReply {
    private final StringBuilder text = new StringBuilder(), reasoning = new StringBuilder();
    private final TreeMap<Integer, Call> calls = new TreeMap<>();
    private final JSONArray reasoningDetails = new JSONArray();
    private String finish = "";
    private long lastPreview;
    private final Consumer<String> preview;

    private static final class Call {
        String id = "";
        final StringBuilder name = new StringBuilder(), arguments = new StringBuilder();
    }
    private StreamReply(Consumer<String> preview) { this.preview = preview; }

    static JSONObject read(InputStream input, boolean responses, Consumer<String> preview) throws Exception {
        var reader = new BufferedReader(new InputStreamReader(input, StandardCharsets.UTF_8.newDecoder()));
        var state = new StreamReply(preview);
        StringBuilder data = new StringBuilder();
        String line;
        while ((line = reader.readLine()) != null) {
            if (line.startsWith("data:")) {
                String value = line.substring(5);
                if (data.length() > 0) data.append('\n');
                data.append(value.startsWith(" ") ? value.substring(1) : value);
            } else if (line.isEmpty() && data.length() > 0) {
                String event = data.toString(); data.setLength(0);
                if (event.equals("[DONE]")) break;
                JSONObject frame = new JSONObject(event);
                if (frame.has("error")) throw new IOException("模型返回流式错误，请重试");
                if (responses) {
                    switch (frame.optString("type")) {
                        case "response.output_text.delta", "response.refusal.delta" -> state.append(frame.getString("delta"));
                        case "response.completed" -> { return ModelClient.decodeResponses(frame.getJSONObject("response").toString()); }
                        case "response.failed", "response.incomplete", "error" -> throw new IOException("模型未完成本次回答");
                    }
                } else {
                    state.chat(frame);
                }
            }
        }
        if (responses || state.finish.isEmpty() || data.length() > 0) throw new IOException("模型回答传输中断，请重试");
        return state.message();
    }

    private void append(String delta) {
        text.append(delta);
        if (!delta.isEmpty() && System.nanoTime() - lastPreview >= 150_000_000L) {
            lastPreview = System.nanoTime();
            int start = Math.max(0, text.length() - 500);
            if (start > 0 && Character.isLowSurrogate(text.charAt(start))) start++;
            preview.accept(text.substring(start));
        }
    }
    private void chat(JSONObject frame) throws Exception {
        JSONArray choices = frame.getJSONArray("choices");
        for (int i = 0; i < choices.length(); i++) {
            JSONObject choice = choices.getJSONObject(i);
            if (choice.optInt("index", 0) != 0) continue;
            if (!finish.isEmpty()) throw new IOException("模型结束后仍返回了回答内容");
            JSONObject delta = choice.getJSONObject("delta");
            if (delta.opt("content") instanceof String s) append(s);
            if (delta.opt("reasoning_content") instanceof String s) reasoning.append(s);
            JSONArray details = delta.optJSONArray("reasoning_details");
            if (details != null) for (int j = 0; j < details.length(); j++) reasoningDetails.put(details.get(j));
            JSONArray pieces = delta.optJSONArray("tool_calls");
            if (pieces != null) for (int j = 0; j < pieces.length(); j++) {
                JSONObject piece = pieces.getJSONObject(j);
                int index = piece.getInt("index");
                if (index < 0 || index >= 8) throw new IOException("模型返回了无效的工具序号");
                Call call = calls.computeIfAbsent(index, k -> new Call());
                if (piece.opt("id") instanceof String id && !id.isEmpty()) {
                    if (!call.id.isEmpty() && !call.id.equals(id)) throw new IOException("流式工具编号不一致");
                    call.id = id;
                }
                JSONObject f = piece.optJSONObject("function");
                if (f != null) {
                    if (f.opt("arguments") instanceof String args) call.arguments.append(args);
                    if (f.opt("name") instanceof String name) call.name.append(name);
                }
            }
            if (choice.opt("finish_reason") instanceof String reason) finish = reason;
        }
    }
    private JSONObject message() throws Exception {
        if (!(calls.isEmpty() ? finish.equals("stop") : finish.equals("tool_calls"))) throw new IOException("模型回答或工具调用未正常结束");
        JSONObject reply = new JSONObject().put("content", text.toString());
        if (reasoning.length() > 0) reply.put("reasoning_content", reasoning.toString());
        if (reasoningDetails.length() > 0) reply.put("reasoning_details", reasoningDetails);
        JSONArray out = new JSONArray();
        for (var item : calls.entrySet()) {
            Call call = item.getValue();
            if (item.getKey() != out.length() || call.id.isEmpty() || call.name.length() == 0) throw new IOException("流式工具调用不完整");
            new JSONObject(call.arguments.toString());
            out.put(new JSONObject().put("id", call.id).put("type", "function").put("function",
                    new JSONObject().put("name", call.name.toString()).put("arguments", call.arguments.toString())));
        }
        return ModelClient.normalizeReply(reply.put("tool_calls", out));
    }
}
