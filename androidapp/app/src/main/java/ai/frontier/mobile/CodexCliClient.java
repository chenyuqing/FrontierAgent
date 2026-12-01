package ai.frontier.mobile;

import android.content.Context;
import android.util.Base64;
import org.json.JSONArray;
import org.json.JSONObject;
import javax.net.ssl.TrustManager;
import javax.net.ssl.TrustManagerFactory;
import javax.net.ssl.X509TrustManager;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.KeyStore;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/** Launches the unmodified official CLI bundled with this APK, on this device. */
final class CodexCliClient implements CancellableModel {
    static final String VERSION = "0.172.0";
    private final Context context;
    private final String endpoint, key, model, effort;
    private volatile Process active;
    private volatile boolean cancelled;
    // Tests may attach a redacted diagnostic sink; production never retains CLI logs.
    java.util.function.Consumer<String> diagnostics;

    CodexCliClient(Context context, String endpoint, String key, String model, String effort) {
        this.context = context.getApplicationContext();
        this.endpoint = providerBase(endpoint);
        this.key = key.trim(); this.model = model.trim(); this.effort = effort;
        if (this.key.isEmpty() || this.model.isEmpty()) throw new IllegalArgumentException("请填写模型名称和 API Key");
    }

    static String providerBase(String endpoint) {
        String base = Endpoint.completions(endpoint);
        base = base.substring(0, base.length() - "/chat/completions".length());
        if (base.endsWith("/responses")) base = base.substring(0, base.length() - "/responses".length());
        return base;
    }

    static File executable(Context context) { return new File(context.getApplicationInfo().nativeLibraryDir, "libcodex.so"); }
    static boolean available(Context context) { return executable(context).canExecute(); }

    @Override public JSONObject chat(JSONArray messages, JSONArray tools) throws Exception {
        if (!available(context)) throw new IOException("当前设备架构没有可运行的 Codex CLI，请安装含对应 64 位组件的版本");
        if (cancelled) throw new InterruptedException();
        File root = Files.createTempDirectory(context.getCacheDir().toPath(), "codex-").toFile();
        try {
            File home = new File(root, "home"), work = new File(root, "work");
            if (!home.mkdirs() || !work.mkdirs()) throw new IOException("无法创建 Codex 工作目录");
            File schema = new File(root, "schema.json"), instructions = new File(root, "instructions.md");
            Files.write(schema.toPath(), CodexReply.schema().toString().getBytes(StandardCharsets.UTF_8));
            Files.write(instructions.toPath(), CodexReply.INSTRUCTIONS.getBytes(StandardCharsets.UTF_8));
            File certificates = writeSystemCertificates(root);
            List<String> args = command(context, model, effort, endpoint, schema, instructions, work);
            JSONObject prompt = new JSONObject().put("conversation", messages).put("tools", tools).put("requested_answer_token_budget", 4096);
            String events = run(args, home, work, certificates, prompt.toString(), 240);
            return CodexReply.parse(CodexReply.finalEvent(events), tools);
        } finally { deleteTree(root); }
    }

    static List<String> command(Context context, String model, String effort, String endpoint,
                                File schema, File instructions, File work) throws Exception {
        List<String> args = new ArrayList<>(Arrays.asList(executable(context).getAbsolutePath(), "--no-daemon", "-a", "never",
                "exec", "--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only", "--json", "--model", model,
                "--output-schema", schema.getAbsolutePath(), "-C", work.getAbsolutePath()));
        for (String flag : new String[]{"shell_tool", "unified_exec", "shell_snapshot", "apps", "plugins", "hooks", "multi_agent", "multi_agent_v2",
                "browser_use", "computer_use", "view_image", "image_generation", "goals", "js_repl", "code_mode", "code_mode_only",
                "code_mode_host", "code_mode_prewarm", "memories", "daemon_auto_start"}) {
            config(args, "features." + flag + "=false");
        }
        config(args, "features.skip_host_skill_discovery=true");
        config(args, "suppress_unstable_features_warning=true");
        config(args, "web_search=\"disabled\""); config(args, "project_doc_max_bytes=0");
        config(args, "model_instructions_file=" + tomlString(instructions.getAbsolutePath()));
        config(args, "developer_instructions=\"\""); config(args, "notify=[]");
        config(args, "model_provider=\"fa_provider\"");
        config(args, "model_providers.fa_provider.name=\"FA configured provider\"");
        config(args, "model_providers.fa_provider.base_url=" + tomlString(endpoint));
        config(args, "model_providers.fa_provider.env_key=\"FA_CODEX_API_KEY\"");
        config(args, "model_providers.fa_provider.wire_api=\"responses\"");
        config(args, "model_providers.fa_provider.supports_websockets=false");
        config(args, "model_providers.fa_provider.request_max_retries=1");
        config(args, "model_providers.fa_provider.stream_max_retries=1");
        config(args, "model_providers.fa_provider.stream_idle_timeout_ms=120000");
        if (effort != null && !effort.isEmpty()) config(args, "model_reasoning_effort=" + tomlString(effort));
        args.add("-"); return args;
    }
    private static void config(List<String> args, String value) { args.add("-c"); args.add(value); }
    // Android JSONObject.quote escapes '/', while TOML does not allow '\/'.
    static String tomlString(String value) { return JSONObject.quote(value).replace("\\/", "/"); }

    String run(List<String> args, File home, File work, File certificates, String input, int timeoutSeconds) throws Exception {
        if (cancelled) throw new InterruptedException();
        ProcessBuilder builder = new ProcessBuilder(args).directory(work).redirectErrorStream(true);
        Map<String, String> env = builder.environment();
        env.clear();
        env.put("PATH", "/system/bin"); env.put("HOME", home.getAbsolutePath()); env.put("CODEX_HOME", home.getAbsolutePath());
        env.put("TMPDIR", home.getAbsolutePath()); env.put("LANG", "C.UTF-8"); env.put("SHELL", "/system/bin/sh");
        env.put("FA_CODEX_API_KEY", key); env.put("NO_COLOR", "1");
        if (certificates != null) env.put("SSL_CERT_FILE", certificates.getAbsolutePath());
        CodexNetwork network = new CodexNetwork(endpoint);
        env.put("HTTPS_PROXY", network.proxyUrl()); env.put("HTTP_PROXY", network.proxyUrl());
        env.put("ALL_PROXY", network.proxyUrl()); env.put("NO_PROXY", "");
        Process process;
        try { process = builder.start(); }
        catch (IOException error) { network.close(); throw new IOException("此设备未能启动内置 Codex CLI，请检查系统和 64 位架构兼容性"); }
        active = process;
        ByteArrayOutputStream captured = new ByteArrayOutputStream();
        Thread drain = new Thread(() -> {
            try (InputStream stream = process.getInputStream()) {
                byte[] buffer = new byte[4096]; int size;
                while ((size = stream.read(buffer)) != -1) {
                    synchronized (captured) {
                        if (captured.size() + size > 2_097_152) captured.reset();
                        captured.write(buffer, 0, size);
                    }
                }
            } catch (IOException ignored) {}
        }, "fa-codex-output");
        drain.setDaemon(true); drain.start();
        try {
            if (cancelled) throw new InterruptedException();
            try (var stdin = process.getOutputStream()) { stdin.write(input.getBytes(StandardCharsets.UTF_8)); }
            if (!process.waitFor(timeoutSeconds, TimeUnit.SECONDS)) {
                if (diagnostics != null) synchronized (captured) { diagnostics.accept(new String(captured.toByteArray(), StandardCharsets.UTF_8).replace(key, "[REDACTED]")); }
                throw new IOException("Codex CLI 等待超时，请检查服务商连接后重试");
            }
            drain.join(2000);
            if (cancelled || Thread.currentThread().isInterrupted()) throw new InterruptedException();
            String log;
            synchronized (captured) { log = new String(captured.toByteArray(), StandardCharsets.UTF_8); }
            if (diagnostics != null && process.exitValue() != 0) diagnostics.accept(log.replace(key, "[REDACTED]"));
            if (process.exitValue() != 0) {
                if (network.connectionFailure() != null) throw network.connectionFailure();
                throw new IOException(errorSummary(log, process.exitValue()));
            }
            return log;
        } finally {
            network.close();
            if (process.isAlive()) process.destroyForcibly();
            if (active == process) active = null;
        }
    }

    private static String errorSummary(String log, int exitCode) {
        String value = log.toLowerCase(Locale.ROOT);
        // Never show raw CLI/provider logs: they can contain credentials or request text.
        if (value.contains("401") || value.contains("403") || value.contains("api key") || value.contains("unauthorized")) return "Codex CLI 认证未通过，请检查服务商 API Key 和访问权限";
        if (value.contains("429")) return "Codex CLI 遇到额度或频率限制，请检查服务商余额并稍后重试";
        if (value.contains("certificate") || value.contains("tls")) return "Codex CLI 未能验证服务器证书，请检查接口地址、系统时间和网络";
        if (value.contains("404") || value.contains("model not found")) return "Codex CLI 未找到模型或 Responses 接口，请核对服务商配置";
        if (value.contains("connect") || value.contains("dns") || value.contains("timed out")) return "Codex CLI 无法连接服务商，请检查模拟器或手机网络";
        return "Codex CLI 未能完成调用（退出码 " + exitCode + "），请核对模型名称、接口地址与服务商的 CLI 支持";
    }

    static File writeSystemCertificates(File root) throws Exception {
        TrustManagerFactory factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        factory.init((KeyStore) null);
        StringBuilder pem = new StringBuilder();
        for (TrustManager manager : factory.getTrustManagers()) if (manager instanceof X509TrustManager trust) {
            for (X509Certificate cert : trust.getAcceptedIssuers()) {
                pem.append("-----BEGIN CERTIFICATE-----\n").append(Base64.encodeToString(cert.getEncoded(), Base64.NO_WRAP))
                        .append("\n-----END CERTIFICATE-----\n");
            }
        }
        if (pem.length() == 0) throw new IOException("无法读取安卓系统受信任证书");
        File result = new File(root, "system-ca.pem"); Files.write(result.toPath(), pem.toString().getBytes(StandardCharsets.US_ASCII)); return result;
    }
    @Override public void cancel() {
        cancelled = true; Process process = active; if (process != null) { process.destroy(); process.destroyForcibly(); }
    }
    static void deleteTree(File root) {
        // Files are local to the current invocation; never follow Codex-created symlinks.
        if (Files.isSymbolicLink(root.toPath())) { root.delete(); return; }
        File[] children = root.listFiles(); if (children != null) for (File child : children) deleteTree(child);
        root.delete();
    }
}
