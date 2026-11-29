package ai.frontier.mobile;

import org.json.JSONArray;
import org.json.JSONObject;
import java.util.UUID;

/** Public configuration only; credentials are encrypted separately by SecureSettings. */
public final class ModelGroup {
    public String id = UUID.randomUUID().toString(), name = "", kind = "chat", endpoint = "https://api.example.com/v1", model = "", transport = "chat", effort = "", size = "", format = "";
    public boolean enabled = true;
    public JSONArray models = new JSONArray();
    public ModelGroup() {}
    public ModelGroup(JSONObject o) {
        id = o.optString("id", id); name = o.optString("name"); kind = o.optString("kind", "chat");
        endpoint = o.optString("endpoint"); model = o.optString("model"); transport = o.optString("transport", "chat");
        effort = o.optString("effort"); size = o.optString("size"); format = o.optString("format"); enabled = o.optBoolean("enabled", true);
        models = o.optJSONArray("models") == null ? new JSONArray() : o.optJSONArray("models");
    }
    public JSONObject json() throws Exception {
        return new JSONObject().put("id", id).put("name", name).put("kind", kind).put("endpoint", endpoint).put("model", model)
                .put("transport", transport).put("effort", effort).put("size", size).put("format", format).put("enabled", enabled).put("models", models);
    }
    public void validate() {
        UUID.fromString(id); Endpoint.resource(endpoint, "models");
        if (!java.util.Arrays.asList("chat", "image").contains(kind) || !java.util.Arrays.asList("chat", "responses", "codex").contains(transport)) throw new IllegalArgumentException("模型类型无效");
        if (name.trim().isEmpty() || model.trim().isEmpty()) throw new IllegalArgumentException("请填写组名称和模型名称");
        if (!java.util.Arrays.asList("", "low", "medium", "high", "xhigh").contains(effort)) throw new IllegalArgumentException("推理强度无效");
        if (!java.util.Arrays.asList("", "b64_json", "url").contains(format)) throw new IllegalArgumentException("图片返回格式无效");
    }
}
