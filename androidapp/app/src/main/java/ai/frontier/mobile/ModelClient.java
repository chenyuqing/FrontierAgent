package ai.frontier.mobile;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;

/** Small OpenAI-compatible Chat Completions transport, executed on a worker thread. */
public final class ModelClient implements CancellableModel {
    private final String endpoint, key, model, effort;
    private final boolean responses;
    private final ProviderHttp http = new ProviderHttp();

    public ModelClient(String endpoint, String key, String model) { this(endpoint,key,model,"",false); }
    public ModelClient(String endpoint, String key, String model, String effort, boolean responses) {
        this.endpoint = Endpoint.resource(endpoint, responses ? "responses" : "chat/completions");
        this.key=key.trim();this.model=model.trim();this.effort=effort;this.responses=responses;
        if(this.key.isEmpty()||this.model.isEmpty())throw new IllegalArgumentException("请填写模型名称和 API Key");
    }
    private java.util.function.Consumer<String> preview;
    private boolean useStreaming = true;
    void onPreview(java.util.function.Consumer<String> listener) { preview = listener; }
    @Override public JSONObject chat(JSONArray messages, JSONArray tools) throws Exception {
        JSONObject payload=payload(model,messages,tools,effort,responses);
        if (preview != null && useStreaming) payload.put("stream", true);
        try {
            try { return request(payload); }
            catch (ProviderHttp.Rejected rejected) {
                if (!payload.optBoolean("stream") || (rejected.code != 400 && rejected.code != 422)) throw rejected;
                useStreaming = false;
                return request(payload.put("stream", false));
            }
        } finally { if (preview != null) preview.accept(""); }
    }
    private JSONObject request(JSONObject payload) throws Exception {
        return http.read(endpoint, key, payload, 2_097_152, (input, type) -> {
                if (type.split(";", 2)[0].trim().equalsIgnoreCase("text/event-stream"))
                    return StreamReply.read(input, responses, preview == null ? ignored -> {} : preview);
                String body = readBounded(input, 2_097_152);
                return responses ? decodeResponses(body) : decodeResponse(body);
        });
    }
    static JSONObject payload(String model,JSONArray messages,JSONArray tools,String effort,boolean responses) throws Exception {
        JSONObject p=new JSONObject().put("model",model).put("stream",false);
        if(!responses){p.put("messages",messages).put("max_tokens",4096);if(tools.length()>0)p.put("tools",tools).put("tool_choice","auto");if(!effort.isEmpty())p.put("reasoning_effort",effort);return p;}
        JSONArray input=new JSONArray(), functions=new JSONArray();
        for(int i=0;i<messages.length();i++){
            JSONObject m=messages.getJSONObject(i);String role=m.optString("role");
            JSONArray items = m.optJSONArray("_response_items");
            if (items != null && role.equals("assistant")) {
                for (int j = 0; j < items.length(); j++) input.put(items.get(j));
                continue;
            }
            if(role.equals("tool")){input.put(new JSONObject().put("type","function_call_output").put("call_id",m.getString("tool_call_id")).put("output",contentText(m)));continue;}
            String text=contentText(m);if(!text.isEmpty())input.put(new JSONObject().put("role",role).put("content",text));
            JSONArray calls=m.optJSONArray("tool_calls");if(calls!=null)for(int j=0;j<calls.length();j++){JSONObject c=calls.getJSONObject(j),f=c.getJSONObject("function");input.put(new JSONObject().put("type","function_call").put("call_id",c.getString("id")).put("name",f.getString("name")).put("arguments",f.getString("arguments")));}
        }
        for(int i=0;i<tools.length();i++){JSONObject f=new JSONObject(tools.getJSONObject(i).getJSONObject("function").toString());f.put("type","function").put("strict",false);functions.put(f);}
        p.put("input",input).put("max_output_tokens",4096).put("store",false).put("include",new JSONArray().put("reasoning.encrypted_content"));
        if(functions.length()>0)p.put("tools",functions).put("tool_choice","auto");
        if(!effort.isEmpty())p.put("reasoning",new JSONObject().put("effort",effort));return p;
    }
    static JSONObject decodeResponses(String body) throws Exception {
        JSONObject response=new JSONObject(body);
        if(!"completed".equals(response.optString("status")))throw new IOException("Responses 回答未完成，请重试或检查接口");
        JSONArray output=response.optJSONArray("output"),calls=new JSONArray();StringBuilder text=new StringBuilder();
        if(output!=null)for(int i=0;i<output.length();i++){
            JSONObject item=output.getJSONObject(i);String type=item.optString("type");
            if(type.equals("function_call"))calls.put(new JSONObject().put("id",item.getString("call_id")).put("type","function").put("function",new JSONObject().put("name",item.getString("name")).put("arguments",item.getString("arguments"))));
            if(type.equals("message")){JSONArray blocks=item.optJSONArray("content");if(blocks!=null)for(int j=0;j<blocks.length();j++){JSONObject b=blocks.getJSONObject(j);if(b.optString("type").equals("output_text") && b.opt("text") instanceof String)text.append(b.getString("text"));else if(b.optString("type").equals("refusal") && b.opt("refusal") instanceof String)text.append(b.getString("refusal"));}}
        }
        return normalizeReply(new JSONObject().put("content",text.toString()).put("tool_calls",calls).put("_response_items", output));
    }
    public void cancel(){http.cancel();}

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
