package ai.frontier.mobile;

import android.app.*;
import android.content.*;
import android.os.Bundle;
import android.graphics.*;
import android.graphics.pdf.PdfDocument;
import android.view.WindowManager;
import org.json.*;
import java.io.*;
import java.nio.file.Files;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicReference;

/** Offline device checks for native exports, PDF extraction, web parsing and lifecycle. */
public final class ImprovementsSmoke extends Instrumentation {
    private MainActivity activity; private AgentApp app; private int checks;
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK));
            app = (AgentApp) activity.getApplication();
            ui(() -> { app.settings.clear(); app.newSession(); app.setMode(0); });
            StringBuilder longText = new StringBuilder();
            for (int i = 1; i <= 45; i++) longText.append("段落标记").append(i).append("END：").append("研究结果需要保留来源、公式和表格，中文段落跨页时不应遗漏。".repeat(8)).append("\n\n");
            String markdown = "# 原生报告导出验收\n\n中文**“加粗引号”**和行内公式 $E=mc^2$。\n\n$$\\frac{a+b}{c}=\\sqrt{2}$$\n\n"
                + "| 项目 | 第一组 | 第二组 | 第三组 | 第四组 | 最后一列 |\n| --- | --- | --- | --- | --- | --- |\n| 宽表格完整显示 | 12 | $x^2$ | 中文数据 | 2026 | 末列可见 LAST-COLUMN |\n\n"
                + "```java\nString message = \"代码内容完整显示\";\nSystem.out.println(message);\n```\n\n" + longText + "\n最终结束标记 FINISH-END。";
            File output = new File(app.getFilesDir(), "report-preview.pdf");
            ui(() -> ReportPdf.write(activity, markdown, "原生报告导出验收", output));
            byte[] bytes = Files.readAllBytes(output.toPath()); require(bytes.length > 1000, "native PDF created");
            String extracted = new String(PdfImport.text(app, bytes, "report-preview.pdf"), java.nio.charset.StandardCharsets.UTF_8);
            Files.write(new File(app.getFilesDir(), "report-extracted.txt").toPath(), extracted.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            require(extracted.contains("--- 第 2 页 ---"), "PDF extraction preserves page markers");
            for (int i = 1; i <= 45; i++) require(extracted.contains("段落标记" + i + "END"), "paragraph survives pagination " + i);
            require(extracted.contains("FINISH-END"), "last page survives");
            require(extracted.replaceAll("\\s+", "").contains("LAST-COLUMN"), "wide table includes last column");
            try (android.os.ParcelFileDescriptor descriptor = android.os.ParcelFileDescriptor.open(output, android.os.ParcelFileDescriptor.MODE_READ_ONLY);
                 android.graphics.pdf.PdfRenderer renderer = new android.graphics.pdf.PdfRenderer(descriptor);
                 android.graphics.pdf.PdfRenderer.Page page = renderer.openPage(0)) {
                require(renderer.getPageCount() > 2, "long report has several pages");
                Bitmap bitmap = Bitmap.createBitmap(1190, 1684, Bitmap.Config.ARGB_8888); bitmap.eraseColor(Color.WHITE);
                page.render(bitmap, null, null, android.graphics.pdf.PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
                try (FileOutputStream stream = new FileOutputStream(new File(app.getFilesDir(), "report-preview.png"))) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream); }
                bitmap.recycle();
            }
            PdfDocument blank = new PdfDocument();
            try (ByteArrayOutputStream data = new ByteArrayOutputStream()) {
                PdfDocument.Page page = blank.startPage(new PdfDocument.PageInfo.Builder(100, 100, 1).create()); blank.finishPage(page); blank.writeTo(data);
                rejects(() -> PdfImport.text(app, data.toByteArray(), "scan.pdf"));
            } finally { blank.close(); }
            rejects(() -> PdfImport.text(app, "broken".getBytes(), "broken.pdf"));
            rejects(() -> PdfImport.text(app, new byte[PdfImport.MAX_BYTES + 1], "large.pdf"));

            String encoded = java.util.Base64.getEncoder().encodeToString("https://source.example/article?lang=中文".getBytes(java.nio.charset.StandardCharsets.UTF_8));
            load("<html><head><title>Fixture</title></head><body><li class='b_algo'><h2><a href='https://www.bing.com/ck/a?u=a1" + encoded + "'>Source title</a></h2></li></body></html>");
            String script = BrowserReader.EXTRACTION_SCRIPT.replace("host=location.hostname", "host='www.bing.com'").replace("location.pathname", "'/search'");
            JSONObject page = new JSONObject(evaluate(script));
            require(page.getJSONArray("results").getJSONObject(0).getString("url").equals("https://source.example/article?lang=中文"), "Bing redirect decoded as Unicode");
            load("<html><body><form id='challenge-form'></form><a href='https://other.example'>unrelated link</a></body></html>");
            page = new JSONObject(evaluate(script)); require(page.getBoolean("challenge") && page.getJSONArray("results").length() == 0, "challenge page not successful search");
            load("<html><body><div class='result'><a class='result__a' href='https://duckduckgo.com/l/?uddg=https%3A%2F%2Fsource.example%2Fduck'>Backup result</a><span class='result__snippet'>Snippet</span></div></body></html>");
            String duck = BrowserReader.EXTRACTION_SCRIPT.replace("host=location.hostname", "host='html.duckduckgo.com'").replace("location.pathname", "'/html/'");
            page = new JSONObject(evaluate(duck)); require(page.getJSONArray("results").getJSONObject(0).getString("url").equals("https://source.example/duck"), "backup result redirect decoded");

            for (boolean extract : new boolean[]{false, true}) {
                CountDownLatch started = new CountDownLatch(1), cancelled = new CountDownLatch(1);
                FathomSearch client = new FathomSearch("https://fixture.invalid", "fixture-key", "automatic", url -> new java.net.HttpURLConnection(url) {
                    public void connect() {}
                    public boolean usingProxy() { return false; }
                    public void disconnect() { cancelled.countDown(); }
                    public int getResponseCode() throws IOException {
                        started.countDown();
                        try { if (!cancelled.await(5, TimeUnit.SECONDS)) throw new IOException("fixture timed out"); }
                        catch (InterruptedException e) { Thread.currentThread().interrupt(); }
                        throw new IOException("connection cancelled");
                    }
                });
                app.browser.configureSearch(client, true, true, true);
                CompletableFuture<Boolean> stopped = CompletableFuture.supplyAsync(() -> {
                    try {
                        if (extract) app.browser.read("https://source.example/cancelled"); else app.browser.search("cancel fixture");
                        return false;
                    } catch (InterruptedException expected) { return true; }
                    catch (Exception failure) { throw new CompletionException(failure); }
                });
                try {
                    require(started.await(3, TimeUnit.SECONDS), "search request started");
                    ui(app.browser::cancel);
                    require(stopped.get(3, TimeUnit.SECONDS), "cancelled Fathom request cannot launch browser fallback");
                } finally { app.browser.cancel(); cancelled.countDown(); app.browser.configureSearch(null, false, true, true); }
            }

            BlockingModel model = new BlockingModel();
            ui(() -> { ModelGroup group = new ModelGroup(); group.name = "离线验收"; group.endpoint = "https://fixture.example/v1"; group.model = "fixture"; app.settings.saveGroup(group,"fixture-key",true); app.start("常亮测试", model); });
            settle(); require(awake(), "foreground running keeps screen awake");
            ui(() -> activity.moveTaskToBack(true)); Thread.sleep(400); require(!awake(), "background releases screen");
            ui(() -> activity.startActivity(new Intent(activity, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))); settle();
            require(awake(), "returning foreground restores screen policy");
            ui(app::cancel); settle(); require(!awake(), "stop immediately releases screen");
            model.done = true;
            for (int i = 0; i < 100 && app.busy(); i++) Thread.sleep(50);
            require(!app.busy(), "stopped task completes");
            app.toolMessage("web_open", new JSONObject().put("url", "https://source.example/fail"), "fixture failure", false, 1234);
            JSONObject step = app.snapshot().getJSONArray("messages").getJSONObject(app.snapshot().getJSONArray("messages").length() - 1);
            require(step.getString("tool_name").equals("web_open") && step.getLong("elapsed_ms") == 1234, "step metadata persists");
            result.putString("result", "PASS: " + checks + " native PDF, search and screen-awake checks"); finish(Activity.RESULT_OK, result);
        } catch (Throwable error) { result.putString("error", android.util.Log.getStackTraceString(error)); finish(Activity.RESULT_CANCELED, result); }
        finally { if (app != null) { app.cancel(); app.settings.clear(); } }
    }
    private void load(String html) throws Exception {
        ui(() -> app.browser.view.loadDataWithBaseURL("https://fixture.invalid/", html, "text/html", "UTF-8", null));
        Thread.sleep(250); waitForIdleSync();
        for (int i=0;i<50;i++) { if ("complete".equals(evaluate("document.readyState"))) return; Thread.sleep(100); }
        throw new AssertionError("fixture load timed out");
    }
    private String evaluate(String script) throws Exception {
        CompletableFuture<String> result = new CompletableFuture<>();
        ui(() -> app.browser.view.evaluateJavascript(script, raw -> { try { result.complete((String)new JSONTokener(raw).nextValue()); } catch(Exception e) { result.completeExceptionally(e); } }));
        return result.get(15, TimeUnit.SECONDS);
    }
    private boolean awake() throws Exception { AtomicReference<Boolean> result = new AtomicReference<>(); ui(() -> result.set((activity.getWindow().getAttributes().flags & WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) != 0)); return result.get(); }
    private void settle() throws Exception { waitForIdleSync(); Thread.sleep(250); }
    private void require(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }
    private interface Work { void run() throws Exception; }
    private void rejects(Work work) throws Exception { try { work.run(); throw new AssertionError("expected PDF rejection"); } catch(IOException expected) { checks++; } }
    private void ui(Work work) throws Exception { AtomicReference<Throwable> error = new AtomicReference<>(); runOnMainSync(() -> { try { work.run(); } catch(Throwable e) { error.set(e); } }); if(error.get()!=null) throw new AssertionError(error.get()); }
    private static final class BlockingModel implements CancellableModel {
        volatile boolean done;
        public JSONObject chat(JSONArray messages, JSONArray tools) throws Exception { while(!done) Thread.sleep(20); return new JSONObject().put("content", "complete"); }
        public void cancel() { done = true; }
    }
}
