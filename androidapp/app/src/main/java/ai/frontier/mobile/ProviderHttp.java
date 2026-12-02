package ai.frontier.mobile;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import org.json.*;

/** Explicit requests only. No redirects, cookies, cache or provider error-body logging. */
public final class ProviderHttp {
    private volatile HttpURLConnection active;
    private volatile boolean cancelled;
    public byte[] request(String url,String key,JSONObject payload,int limit) throws Exception {
        return read(url, key, payload, limit, (in, type) -> {
            var out = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192]; int n;
            while ((n = in.read(buffer)) != -1) out.write(buffer, 0, n);
            return out.toByteArray();
        });
    }
    static final class Rejected extends IOException {
        final int code;
        Rejected(int code, String message) { super(message); this.code = code; }
    }
    interface Decoder<T> { T decode(InputStream input, String type) throws Exception; }
    <T> T read(String url, String key, JSONObject payload, int limit, Decoder<T> decoder) throws Exception {
        URI uri=URI.create(url);
        if(!"https".equalsIgnoreCase(uri.getScheme())||uri.getHost()==null||uri.getUserInfo()!=null)throw new IOException("接口必须使用 HTTPS");
        if(key.indexOf('\r')>=0||key.indexOf('\n')>=0)throw new IOException("API Key 格式无效");
        if(cancelled||Thread.currentThread().isInterrupted())throw new InterruptedException();
        HttpURLConnection c=(HttpURLConnection)uri.toURL().openConnection();active=c;
        try {
            c.setConnectTimeout(20_000);c.setReadTimeout(payload==null?30_000:120_000);c.setInstanceFollowRedirects(false);c.setUseCaches(false);
            c.setRequestProperty("Accept", payload != null && payload.optBoolean("stream") ? "text/event-stream, application/json" : "application/json");
            if(!key.isEmpty())c.setRequestProperty("Authorization","Bearer "+key.trim());
            if(payload!=null){c.setRequestMethod("POST");c.setDoOutput(true);c.setRequestProperty("Content-Type","application/json; charset=utf-8");
                byte[] body=payload.toString().getBytes(StandardCharsets.UTF_8);c.setFixedLengthStreamingMode(body.length);try(var out=c.getOutputStream()){out.write(body);}}
            int code=c.getResponseCode();
            if(code<200||code>=300)throw new Rejected(code, (switch(code){case 401,403->"认证失败，请检查这个模型组的密钥和权限";case 404,405->"接口或模型不存在，请核对地址，模型列表也可手填";case 429->"请求过于频繁或额度不足";default->"服务请求失败，请检查接口或稍后重试";})+"（HTTP "+code+"）");
            if(c.getContentLengthLong()>limit)throw new IOException("响应内容过大");
            try (InputStream in = new FilterInputStream(c.getInputStream()) {
                int total;
                private void count(int n) throws IOException {
                    if (cancelled || Thread.currentThread().isInterrupted()) throw new InterruptedIOException();
                    if (n > 0 && (total += n) > limit) throw new IOException("响应内容过大");
                }
                @Override public int read(byte[] b, int off, int len) throws IOException {
                    int n = super.read(b, off, len); count(n); return n;
                }
                @Override public int read() throws IOException { int n = super.read(); count(n < 0 ? 0 : 1); return n; }
            }) {
                return decoder.decode(in, c.getContentType() == null ? "" : c.getContentType());
            }
        }finally{c.disconnect();if(active==c)active=null;}
    }
    public JSONArray models(String endpoint,String key) throws Exception {
        if(key.trim().isEmpty())throw new IOException("请填写 API Key");
        return decodeModels(new String(request(Endpoint.resource(endpoint,"models"),key,null,2_097_152),StandardCharsets.UTF_8));
    }
    static JSONArray decodeModels(String body) throws Exception {
        Object parsed=new JSONTokener(body).nextValue();JSONArray list=null;
        if(parsed instanceof JSONArray a)list=a;
        if(parsed instanceof JSONObject o)list=o.optJSONArray("data")!=null?o.optJSONArray("data"):o.optJSONArray("models");
        if(list==null)throw new IOException("模型列表格式不兼容，仍可手动填写模型");
        java.util.TreeSet<String> ids=new java.util.TreeSet<>();
        for(int i=0;i<list.length();i++){
            Object value=list.opt(i);Object raw=value instanceof JSONObject?((JSONObject)value).opt("id"):value;String id=raw instanceof String?(String)raw:"";
            id=id.trim();if(!id.isEmpty()&&id.length()<=200&&!id.matches(".*[\\p{Cntrl}].*"))ids.add(id);
        }
        if(ids.isEmpty())throw new IOException("接口未返回可用模型，仍可手动填写");
        JSONArray result=new JSONArray();for(String id:ids)result.put(id);return result;
    }
    public void cancel(){cancelled=true;HttpURLConnection c=active;if(c!=null)c.disconnect();}
}
