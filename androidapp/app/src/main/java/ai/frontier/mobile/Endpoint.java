package ai.frontier.mobile;

import java.net.URI;

/** Only user-configured HTTPS endpoints receive an Authorization header. */
public final class Endpoint {
    private Endpoint() {}

    public static String completions(String value) {
        String clean = value.trim().replaceAll("/+$", "");
        URI uri;
        try { uri = URI.create(clean); }
        catch (IllegalArgumentException e) { throw new IllegalArgumentException("接口地址格式不正确"); }
        if (!"https".equalsIgnoreCase(uri.getScheme()) || uri.getHost() == null
                || uri.getRawUserInfo() != null || uri.getFragment() != null || uri.getQuery() != null) {
            throw new IllegalArgumentException("请填写 HTTPS 接口地址，不要包含密钥、查询参数或锚点");
        }
        return clean.endsWith("/chat/completions") ? clean : clean + "/chat/completions";
    }

    public static String resource(String value, String resource) {
        String base = completions(value);
        base = base.substring(0, base.length() - "/chat/completions".length());
        for (String suffix : new String[]{"/responses", "/images/generations", "/models"}) {
            if (base.endsWith(suffix)) { base = base.substring(0, base.length() - suffix.length()); break; }
        }
        return base + "/" + resource;
    }

    public static String web(String value) {
        URI uri;
        try { uri = URI.create(value.trim()); }
        catch (Exception e) { throw new IllegalArgumentException("网页地址格式不正确"); }
        String host = uri.getHost();
        if (!"https".equalsIgnoreCase(uri.getScheme()) || host == null || uri.getRawUserInfo() != null) {
            throw new IllegalArgumentException("浏览器只打开 HTTPS 网页");
        }
        // Research must not read services on this phone or the local network.
        String lower = host.toLowerCase(java.util.Locale.ROOT);
        if (lower.equals("localhost") || lower.endsWith(".local") || lower.endsWith(".localhost")
                || lower.matches("[0-9.]+") || lower.contains(":")) {
            throw new IllegalArgumentException("资料检索不访问本机或 IP 地址");
        }
        return uri.toString();
    }
}
