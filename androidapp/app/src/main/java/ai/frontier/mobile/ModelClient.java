package ai.frontier.mobile;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.IOException;
import java.net.HttpURLConnection;
import java.net.URI;
import java.nio.charset.StandardCharsets;

/** Small OpenAI-compatible Chat Completions transport, executed on a worker thread. */
public final class ModelClient implements CancellableModel {
    private final String endpoint, key, model;
    private volatile HttpURLConnection active;
    private volatile boolean cancelled;

    public ModelClient(String endpoint, String key, String model) {
        this.endpoint = Endpoint.completions(endpoint);
        this.key = key.trim();
        this.model = model.trim();
        if (this.key.trim().isEmpty() || this.model.trim().isEmpty()) throw new IllegalArgumentException("请填写模型名称和 API Key");
    }

    @Override public JSONObject chat(JSONArray messages, JSONArray tools) throws Exception {
        if (cancelled || Thread.currentThread().isInterrupted()) throw new InterruptedException();
        HttpURLConnection connection = (HttpURLConnection) URI.create(endpoint).toURL().openConnection();
        active = connection;
        try {
            connection.setConnectTimeout(20_000);
            connection.setReadTimeout(120_000);
            connection.setInstanceFollowRedirects(false); // Never send the key to a redirected host.
            connection.setRequestMethod("POST");
            connection.setDoOutput(true);
            connection.setRequestProperty("Authorization", "Bearer " + key);
            connection.setRequestProperty("Content-Type", "application/json; charset=utf-8");
            JSONObject payload = new JSONObject().put("model", model).put("messages", messages)
                    .put("stream", false).put("max_tokens", 4096);
            if (tools.length() > 0) payload.put("tools", tools).put("tool_choice", "auto");
            byte[] request = payload.toString().getBytes(StandardCharsets.UTF_8);
            connection.setFixedLengthStreamingMode(request.length);
            try (var out = connection.getOutputStream()) { out.write(request); }
            int code = connection.getResponseCode();
            if (code < 200 || code >= 300) {
                String reason = switch (code) {
                    case 401, 403 -> "认证失败，请检查 API Key 和接口权限";
                    case 404 -> "未找到模型或接口，请检查模型名称和接口地址";
                    case 429 -> "额度不足或请求过于频繁，请稍后重试";
                    default -> "模型服务暂不可用";
                };
                // Provider error bodies may echo a credential. Never surface them.
                throw new IOException(reason + "（HTTP " + code + "）");
            }
            String body;
            try (InputStream input = connection.getInputStream()) { body = readBounded(input, 2_097_152); }
            return decodeResponse(body);
        } finally {
            connection.disconnect();
            if (active == connection) active = null;
        }
    }

    public void cancel() {
        cancelled = true;
        HttpURLConnection connection = active;
        if (connection != null) connection.disconnect();
    }

    static JSONObject decodeResponse(String body) throws Exception {
        JSONObject response = new JSONObject(body);
        JSONArray choices = response.optJSONArray("choices");
        if (choices == null || choices.length() == 0) throw new IOException("模型未返回回答，请检查接口是否兼容 Chat Completions");
        JSONObject choice = choices.getJSONObject(0);
        if ("length".equals(choice.optString("finish_reason"))) throw new IOException("模型回答超过单次长度限制，请缩小任务后重试");
        if ("content_filter".equals(choice.optString("finish_reason"))) throw new IOException("模型服务未提供这次回答，请调整问题后重试");
        return normalizeReply(choice.getJSONObject("message"));
    }

    /** Android's optString converts JSONObject.NULL to the literal string "null". */
    static String contentText(JSONObject message) throws IOException {
        Object value = message.opt("content");
        if (value == null || value == JSONObject.NULL) return "";
        if (value instanceof String) return (String) value;
        if (value instanceof JSONArray blocks) {
            StringBuilder text = new StringBuilder();
            for (int i = 0; i < blocks.length(); i++) {
                JSONObject block = blocks.optJSONObject(i);
                if (block == null || !"text".equals(block.optString("type")) || !(block.opt("text") instanceof String)) {
                    throw new IOException("模型返回了不支持的内容格式，请选择支持文字与工具调用的模型");
                }
                text.append((String) block.opt("text"));
            }
            return text.toString();
        }
        throw new IOException("模型返回了不支持的正文格式，请检查接口兼容性");
    }

    static JSONObject normalizeReply(JSONObject message) throws Exception {
        String text = contentText(message);
        Object rawCalls = message.opt("tool_calls");
        if (rawCalls != null && rawCalls != JSONObject.NULL && !(rawCalls instanceof JSONArray)) {
            throw new IOException("模型的工具调用格式不兼容，请检查接口是否支持 tools");
        }
        JSONArray calls = message.optJSONArray("tool_calls");
        boolean hasCalls = calls != null && calls.length() > 0;
        if (text.trim().isEmpty() && !hasCalls) {
            throw new IOException("模型未返回正文或工具调用，请重试或更换模型；思考内容不能作为最终回答");
        }
        JSONObject normalized = new JSONObject(message.toString());
        normalized.put("content", text.isEmpty() ? JSONObject.NULL : text);
        if (!hasCalls) normalized.remove("tool_calls");
        return normalized;
    }

    static String readBounded(InputStream input, int limit) throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        byte[] buffer = new byte[8192];
        int count;
        while ((count = input.read(buffer)) != -1) {
            if (output.size() + count > limit) throw new IOException("响应内容过大");
            output.write(buffer, 0, count);
        }
        return new String(output.toByteArray(), StandardCharsets.UTF_8);
    }
}
