package ai.frontier.mobile;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.os.Bundle;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/** Opt-in real provider test. Credentials arrive over an adb-forwarded loopback
 * socket, remain in memory, and are never embedded in either APK or settings. */
public final class CodexSmoke extends Instrumentation {
    @Override public void onCreate(Bundle arguments) { super.onCreate(arguments); start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            if (!CodexCliClient.available(getTargetContext())) throw new AssertionError("CLI missing from installed native libraries");
            ProcessBuilder versionBuilder = new ProcessBuilder(CodexCliClient.executable(getTargetContext()).getAbsolutePath(), "--version").redirectErrorStream(true);
            versionBuilder.environment().put("HOME", getTargetContext().getCacheDir().getAbsolutePath());
            versionBuilder.environment().put("CODEX_HOME", getTargetContext().getCacheDir().getAbsolutePath());
            Process version = versionBuilder.start();
            String versionText = new String(version.getInputStream().readAllBytes(), StandardCharsets.UTF_8).trim();
            if (version.waitFor() != 0 || !versionText.contains(CodexCliClient.VERSION)) throw new AssertionError("Official CLI failed to launch: " + versionText);
            result.putString("cli_version", versionText);
            result.putInt("android_uid", android.os.Process.myUid());
            JSONObject connection;
            try (ServerSocket server = new ServerSocket(46783, 1, InetAddress.getByName("127.0.0.1"))) {
                sendStatus(1, result);
                server.setSoTimeout(120000);
                try (Socket socket = server.accept()) {
                    socket.setSoTimeout(10000);
                    String line = new BufferedReader(new InputStreamReader(socket.getInputStream(), StandardCharsets.UTF_8)).readLine();
                    connection = new JSONObject(line);
                }
            }
            CodexCliClient client = new CodexCliClient(getTargetContext(), connection.getString("base_url"), connection.getString("key"),
                    connection.getString("model"), connection.optString("effort", ""));
            client.diagnostics = log -> {
                if (log.contains("error") || log.contains("Error")) {
                    Bundle diagnostic = new Bundle(); diagnostic.putString("diagnostic", log.substring(Math.max(0, log.length() - 6000))); sendStatus(4, diagnostic);
                }
            };
            result.putString("model", connection.getString("model"));
            JSONObject reply = client.chat(new JSONArray().put(new JSONObject().put("role", "user")
                    .put("content", "这是安卓本机 Codex CLI 连通性测试。请只回复：安卓 CLI 测试通过。")), new JSONArray());
            result.putString("text_answer", ModelClient.contentText(reply));
            sendStatus(2, result);
            Activity activity = startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            AgentApp app = (AgentApp) activity.getApplication();
            app.newSession();
            String nonce = UUID.randomUUID().toString();
            String path = app.workspace().importText("cli-proof.txt", nonce.getBytes(StandardCharsets.UTF_8));
            Set<String> executed = new HashSet<>();
            String prompt = "这是验收任务。请先调用 read_file 读取 " + path
                    + "，调用 web_search 搜索 IANA example domains，再调用 web_open 读取 https://www.iana.org/help/example-domains 。"
                    + "将文件中的完整校验码和网页标题写入 outputs/cli-proof.md。最后用中文简要回复校验码与网页内容，附来源链接。";
            app.message("user", prompt);
            new AgentEngine().run(client, (name, args) -> {
                String value = switch (name) {
                    case "read_file" -> app.workspace().read(args.getString("path"));
                    case "write_file" -> app.workspace().write(args.getString("path"), args.getString("content"));
                    case "web_search" -> app.browser.search(args.getString("query"));
                    case "web_open" -> app.browser.read(args.getString("url"));
                    case "list_files" -> app.workspace().list().toString();
                    case "set_plan" -> "计划已记录";
                    default -> throw new IOException("Unknown tool");
                };
                executed.add(name); return value;
            }, new AgentEngine.Observer() {
                public void status(String text) { Bundle status = new Bundle(); status.putString("progress", text); sendStatus(3, status); }
                public void message(String role, String text) {
                    if (text.equals("null")) throw new AssertionError("null visible");
                    app.message(role, text);
                }
                public void checkpoint(JSONArray history) {}
                public boolean cancelled() { return false; }
                public void toolResult(String name, JSONObject args, String text, boolean success) { app.toolMessage(name, args, text, success); }
            }, new JSONArray(), prompt, true);
            if (!executed.containsAll(Arrays.asList("read_file", "write_file", "web_search", "web_open"))) throw new AssertionError("Real model did not complete required tool flow: " + executed);
            String file = app.workspace().read("outputs/cli-proof.md");
            if (!file.contains(nonce) || !file.contains("Example Domains")) throw new AssertionError("Tool results missing in saved file");
            result.putString("tools", executed.toString());
            File[] leftovers = getTargetContext().getCacheDir().listFiles((dir, name) -> name.startsWith("codex-"));
            if (leftovers != null && leftovers.length != 0) throw new AssertionError("CLI invocation files retained");
            if (app.settings.configured()) throw new AssertionError("test credential persisted in settings");
            result.putString("stream", "PASS: official CLI launched inside Android app, real current-model text, live search/open and local read/write tool loop\n");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable error) {
            result.putString("stream", "FAIL: " + error.getClass().getSimpleName() + ": " + error.getMessage() + "\n");
            finish(Activity.RESULT_CANCELED, result);
        }
    }
}
