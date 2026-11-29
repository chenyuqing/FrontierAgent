package ai.frontier.mobile;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.os.Bundle;
import org.json.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/** Natural document research plus follow-up via the actual on-device model and app lifecycle. */
public final class DocumentSmoke extends Instrumentation {
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        Bundle result = new Bundle(); AgentApp app = null;
        try {
            JSONObject connection;
            try (ServerSocket server = new ServerSocket(46783, 1, InetAddress.getByName("127.0.0.1"))) {
                Bundle ready = new Bundle(); ready.putString("progress", "Android document test ready"); sendStatus(1, ready);
                server.setSoTimeout(120000);
                try (Socket socket = server.accept()) {
                    socket.setSoTimeout(10000);
                    connection = new JSONObject(new BufferedReader(new InputStreamReader(socket.getInputStream(), StandardCharsets.UTF_8)).readLine());
                }
            }
            Activity activity = startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            app = (AgentApp) activity.getApplication(); app.settings.clear(); app.newSession(); app.setMode(2); app.setResearchScope("documents");
            String longDocument = "# 星舟试点说明（虚构验收材料）\n\n文档包含历史会议索引和文末的有效条款。索引不代表现行规则。\n"
                    + "历史会议索引：讨论过程未形成正式条款，请以文末生效章节为准。\n".repeat(1000)
                    + "\n## 当前生效的试点条款\n\n试点适用对象为已报名并收到确认的内部设计团队，暂不向公众开放。\n"
                    + "试点资料保留三十天，到期后从试点环境删除；该期限不代表正式版的保存政策。\n"
                    + "试点拟于二〇二六年十二月十五日开始，需通过内部验收后另行确认，不是已承诺上线日。\n"
                    + "正式公开版本的发布日期和收费方案尚未确定，不应根据试点安排推断。\n";
            app.workspace().importText("试点说明.txt", longDocument.getBytes(StandardCharsets.UTF_8));
            String question = "请根据我导入的试点说明，分析适用对象、资料保存周期、试点与正式开放安排及不确定性。"
                    + "定位相关条款后核对全文中的有效规定，生成带出处的中文研究报告。只依据导入资料，不需要查网页。";
            app.start(question, client(app, connection)); awaitResearch(app, "首次资料研究");
            JSONObject first = app.snapshot().getJSONObject("research_state");
            if (!new ResearchState(first).done() || !first.getString("phase").equals("complete")) throw new AssertionError("initial document report incomplete");
            if (first.getJSONArray("notes").length() < 3 || first.getJSONArray("questions").length() < 2) throw new AssertionError("missing document research depth");
            boolean tail = false, searched = false;
            for (int i = 0; i < first.getJSONArray("sources").length(); i++) if (first.getJSONArray("sources").getJSONObject(i).optInt("text_start") > 24000) tail = true;
            for (int i = 0; i < first.getJSONArray("attempts").length(); i++) if (first.getJSONArray("attempts").getJSONObject(i).optString("tool").equals("search_files")) searched = true;
            if (!tail || !searched) throw new AssertionError("model failed to search and read long document tail");
            String originalPath = first.getString("report_path"), originalReport = app.workspace().readAll(originalPath);
            if (!originalReport.contains("未进行外部联网核实") || originalReport.length() < 500) throw new AssertionError("scope or report depth missing");
            String sessionId = app.snapshot().getString("id");
            File saved = new File(app.getFilesDir(), "sessions/" + sessionId + ".json");
            app.newSession(); app.load(saved);
            if (!app.researchScope().equals("documents")) throw new AssertionError("scope not persisted on reload");
            app.workspace().importText("补充说明.txt", ("# 星舟试点补充说明（虚构验收材料）\n\n"
                    + "本说明适用于同一试点；对象、开始条件与三十天资料保留期均沿用原试点说明。\n"
                    + "试点结束前，团队管理员可以导出本团队的 Markdown 报告和 CSV 记录，普通成员不能导出。\n"
                    + "导出必须在资料到期删除前完成，删除后不能恢复，也不提供补发服务。\n"
                    + "每份导出文件只能保存在团队批准的存储空间，分享前需移除示例中的个人信息。\n").getBytes(StandardCharsets.UTF_8));
            String followup = "我又导入了补充说明。请保留已有研究，增加对试点结束前的资料导出方式、权限、期限和注意事项的分析。"
                    + "核对两份文件的关系，更新完整报告，并保留原版以便对照。";
            app.start(followup, client(app, connection)); awaitResearch(app, "追加资料并深化");
            JSONObject session = app.snapshot(), last = session.getJSONObject("research_state");
            if (!last.getString("phase").equals("complete") || !first.getString("id").equals(last.getString("id"))) throw new AssertionError("follow-up reset notebook or did not finish");
            if (last.getJSONArray("sources").length() <= first.getJSONArray("sources").length()
                    || last.getJSONArray("notes").length() <= first.getJSONArray("notes").length()) throw new AssertionError("new document evidence missing");
            for (int i = 0; i < first.getJSONArray("sources").length(); i++) {
                JSONObject before = first.getJSONArray("sources").getJSONObject(i), after = last.getJSONArray("sources").getJSONObject(i);
                if (!before.getString("id").equals(after.getString("id")) || !before.getString("text").equals(after.getString("text"))) throw new AssertionError("old source identity or content changed");
            }
            if (!app.workspace().readAll(originalPath).equals(originalReport) || originalPath.equals(last.getString("report_path"))) throw new AssertionError("old report lost");
            String report = app.workspace().readAll(last.getString("report_path"));
            if (!report.contains("导出") || !report.contains("[S") || !report.contains("未进行外部联网核实")) throw new AssertionError("revised report incomplete");
            for (int i = 0; i < last.getJSONArray("attempts").length(); i++) if (last.getJSONArray("attempts").getJSONObject(i).getString("tool").startsWith("web_")) throw new AssertionError("document-only scope used web");
            for (int i = 0; i < session.getJSONArray("messages").length(); i++) {
                JSONObject message = session.getJSONArray("messages").getJSONObject(i);
                if (message.optString("content").equals("null")) throw new AssertionError("null bubble");
                if (message.optString("role").equals("assistant") && !last.getString("id").equals(message.optString("research_id"))) throw new AssertionError("report citations missing notebook identity");
            }
            JSONObject exported = new JSONObject(app.workspace().readAll(last.getString("evidence_path")));
            JSONObject record = new JSONObject().put("model", connection.getString("model")).put("question", question).put("followup", followup)
                    .put("first", new ResearchState(first).notebook()).put("last", exported).put("original_report", originalReport).put("report", report)
                    .put("session_id", sessionId).put("searched_long_file", searched).put("read_past_24000", tail);
            Files.write(new File(app.getFilesDir(), "document-test-result.json").toPath(), record.toString(2).getBytes(StandardCharsets.UTF_8));
            result.putInt("initial_turns", first.getInt("turns")); result.putInt("total_turns", last.getInt("turns"));
            result.putInt("questions", last.getJSONArray("questions").length()); result.putInt("sources", last.getJSONArray("sources").length());
            result.putInt("evidence", last.getJSONArray("notes").length()); result.putString("model", connection.getString("model"));
            result.putString("original_path", originalPath); result.putString("revised_path", last.getString("report_path"));
            result.putString("stream", "PASS: natural document research and revision completed with real model, long-file search, preserved evidence and report versions\n");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable error) {
            if (app != null && app.busy()) app.cancel();
            if (app != null) {
                try { Files.write(new File(app.getFilesDir(), "document-test-failure.json").toPath(), app.snapshot().toString(2).getBytes(StandardCharsets.UTF_8)); } catch (Exception ignored) {}
            }
            result.putString("stream", "FAIL: " + error.getClass().getSimpleName() + ": " + error.getMessage() + "\n");
            finish(Activity.RESULT_CANCELED, result);
        }
    }
    private CodexCliClient client(AgentApp app, JSONObject connection) throws Exception {
        return new CodexCliClient(app, connection.getString("base_url"), connection.getString("key"), connection.getString("model"), connection.optString("effort", ""));
    }
    private void awaitResearch(AgentApp app, String label) throws Exception {
        long deadline = System.currentTimeMillis() + 600000; String previous = "";
        while (app.busy() && System.currentTimeMillis() < deadline) {
            JSONObject state = app.snapshot().optJSONObject("research_state");
            String progress = label + " · " + app.status() + (state == null ? "" : " · sources=" + state.getJSONArray("sources").length() + " evidence=" + state.getJSONArray("notes").length());
            if (!progress.equals(previous)) { Bundle update = new Bundle(); update.putString("progress", progress); sendStatus(3, update); previous = progress; }
            Thread.sleep(500);
        }
        if (app.busy()) { app.cancel(); throw new AssertionError("document task timed out"); }
    }
}
