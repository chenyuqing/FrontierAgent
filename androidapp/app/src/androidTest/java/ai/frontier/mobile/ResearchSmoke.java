package ai.frontier.mobile;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.os.Bundle;
import org.json.JSONObject;
import org.json.JSONArray;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;

/** Real natural-language task through the same AgentApp entry used by the UI. */
public final class ResearchSmoke extends Instrumentation {
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        Bundle result = new Bundle(); AgentApp app = null;
        try {
            JSONObject connection;
            try (ServerSocket server = new ServerSocket(46783, 1, InetAddress.getByName("127.0.0.1"))) {
                Bundle ready = new Bundle(); ready.putString("progress", "Android research test ready"); sendStatus(1, ready);
                server.setSoTimeout(120000);
                try (Socket socket = server.accept()) {
                    socket.setSoTimeout(10000);
                    connection = new JSONObject(new BufferedReader(new InputStreamReader(socket.getInputStream(), StandardCharsets.UTF_8)).readLine());
                }
            }
            Activity activity = startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            app = (AgentApp) activity.getApplication(); app.settings.clear(); app.newSession(); app.setMode(2);
            CodexCliClient client = new CodexCliClient(app, connection.getString("base_url"), connection.getString("key"),
                    connection.getString("model"), connection.optString("effort", ""));
            // No tool names, prewritten plan, injected answers, or canned model responses.
            String question = "调研 example.com 和 example.org 的文档用途与注册限制，并说明是否适合用作生产应用的 HTTP 依赖。"
                    + "请核对一手资料，区分有来源支持的事实和你的建议，生成带来源的中文研究报告。";
            app.start(question, client);
            long deadline = System.currentTimeMillis() + 1_100_000; String previous = "";
            while (app.busy() && System.currentTimeMillis() < deadline) {
                JSONObject notebook = app.snapshot().optJSONObject("research_state");
                String progress = app.status() + (notebook == null ? "" : " · sources=" + notebook.getJSONArray("sources").length()
                        + " evidence=" + notebook.getJSONArray("notes").length());
                if (!progress.equals(previous)) { Bundle update = new Bundle(); update.putString("progress", progress); sendStatus(3, update); previous = progress; }
                Thread.sleep(500);
            }
            if (app.busy()) { app.cancel(); throw new AssertionError("research time limit"); }
            JSONObject session = app.snapshot(), state = session.getJSONObject("research_state");
            result.putString("phase", state.getString("phase"));
            result.putString("last_status", app.status());
            result.putInt("queries", state.getJSONArray("queries").length());
            result.putInt("sources", state.getJSONArray("sources").length());
            result.putInt("evidence", state.getJSONArray("notes").length());
            result.putInt("model_turns", state.getInt("turns"));
            result.putString("review", state.getJSONObject("review").toString());
            if (!new ResearchState(state).done()) {
                JSONArray messages = session.getJSONArray("messages");
                result.putString("last_messages", messages.toString().substring(Math.max(0, messages.toString().length() - 5000)));
                throw new AssertionError("natural research task did not complete");
            }
            if (state.getJSONArray("questions").length() < 2 || state.getJSONArray("notes").length() < 2) throw new AssertionError("no subquestion evidence");
            String report = app.workspace().readAll(state.getString("report_path"));
            if (!report.contains("[S") || !report.contains("来源") || report.length() < 500) throw new AssertionError("report lacks depth or citations");
            if (state.getString("phase").equals("limited") && (!report.contains("尚未完成全部核实")
                    || state.getJSONObject("review").optString("limitations").length() < 12))
                throw new AssertionError("limited report did not disclose verification gaps");
            JSONObject evidence = new JSONObject(app.workspace().readAll(state.getString("evidence_path")));
            if (evidence.getJSONArray("notes").length() != state.getJSONArray("notes").length()) throw new AssertionError("evidence not exported");
            for (int i = 0; i < session.getJSONArray("messages").length(); i++) {
                if (session.getJSONArray("messages").getJSONObject(i).optString("content").equals("null")) throw new AssertionError("null bubble");
            }
            result.putString("report", report);
            result.putString("report_path", state.getString("report_path"));
            result.putString("model", connection.getString("model"));
            java.nio.file.Files.write(new File(app.getFilesDir(), "research-test-result.json").toPath(),
                    new JSONObject().put("model", connection.getString("model")).put("question", question)
                            .put("state", evidence).put("report", report).toString(2).getBytes(StandardCharsets.UTF_8));
            sendStatus(4, result);
            result.putString("stream", "PASS: natural question completed deep research through AgentApp with real model, sources, evidence, review and saved report\n");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable error) {
            if (app != null && app.busy()) app.cancel();
            result.putString("stream", "FAIL: " + error.getClass().getSimpleName() + ": " + error.getMessage() + "\n");
            finish(Activity.RESULT_CANCELED, result);
        }
    }
}
