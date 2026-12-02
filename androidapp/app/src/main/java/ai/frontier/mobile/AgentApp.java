package ai.frontier.mobile;

import android.app.Application;
import android.content.Intent;
import android.os.Handler;
import android.os.Looper;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.Comparator;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** Owns work across activity recreation. The foreground service keeps work visible. */
public final class AgentApp extends Application {
    public SecureSettings settings;
    public BrowserReader browser;
    public final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private volatile Runnable listener;
    private volatile boolean busy, stopped;
    private volatile CancellableModel client;
    private volatile ImageClient imageClient;
    private volatile CountDownLatch foregroundReady;
    private JSONObject session;
    private Workspace workspace;
    private String status = "准备就绪";
    public String draft = "";
    private final Runnable draftSave = this::flushDraft;
    public synchronized void setDraft(String value) {
        if (value.equals(draft)) return;
        draft = value; main.removeCallbacks(draftSave); main.postDelayed(draftSave, 400);
    }
    synchronized void flushDraft() {
        main.removeCallbacks(draftSave);
        if (session == null) return;
        try { if (!draft.equals(session.optString("draft"))) { session.put("draft", draft); save(); } }
        catch (Exception error) { status("保存草稿失败，请检查手机存储空间"); }
    }
    private volatile String preview = "";
    private volatile Runnable previewListener;
    void onPreview(Runnable listener) { previewListener = listener; }
    String preview() { return preview; }
    private void preview(String value) {
        preview = value;
        main.post(() -> { if (previewListener != null) previewListener.run(); });
    }
    public static final String[] MODES = {"普通对话", "联网问答", "深度研究"};
    private int mode = 2;

    @Override public void onCreate() {
        super.onCreate();
        settings = new SecureSettings(this);
        try { browser = new BrowserReader(this); } catch (Exception ignored) { browser = null; }
        try {
            File[] sessions = sessionFiles();
            if (sessions.length > 0) load(sessions[0]); else newSession();
        } catch (Exception e) {
            try { newSession(); status = "已新建会话；上一份记录无法读取"; }
            catch (Exception failure) { status = "手机存储暂不可用，请释放空间后重启"; }
        }
    }

    public void subscribe(Runnable listener) { this.listener = listener; }
    public void unsubscribe(Runnable listener) { if (this.listener == listener) this.listener = null; }
    private volatile boolean importing;
    public synchronized boolean beginImport() { if (busy || importing) return false; importing = true; changed(); return true; }
    public boolean importing() { return importing; }
    void importDocument(Runnable operation) { worker.execute(operation); }
    public synchronized void endImport() { importing = false; changed(); }
    public boolean busy() { return busy || importing; }
    public boolean keepsScreenAwake() { return busy && !stopped; }
    void foregroundStarted() {
        CountDownLatch ready = foregroundReady;
        if (ready != null) ready.countDown();
    }
    public synchronized String status() { return status; }
    public synchronized JSONObject snapshot() {
        try { return new JSONObject(session.toString()); } catch (Exception e) { return new JSONObject(); }
    }
    public synchronized Workspace workspace() { return workspace; }
    public synchronized int mode() { return mode; }
    public synchronized String researchScope() { return session.optString("research_scope", "web"); }
    public synchronized void setResearchScope(String scope) throws Exception {
        if (busy || importing || session.has("pending_group")) throw new IOException("请完成或恢复当前任务后调整范围");
        if (!Arrays.asList("web", "documents").contains(scope)) throw new IOException("研究范围无效");
        if (scope.equals(researchScope())) return;
        if (session.has("research_state")) throw new IOException("本会话已有研究证据；请新建会话后选择新的范围");
        session.put("research_scope", scope); save(); changed();
    }
    public synchronized void setMode(int value) throws Exception {
        if (busy || importing || session.has("pending_group")) throw new IOException("请完成或恢复当前任务后切换模式");
        if (value < 0 || value >= MODES.length) throw new IllegalArgumentException("模式无效");
        mode = value; session.put("mode", value); save();
        getSharedPreferences("preferences", MODE_PRIVATE).edit().putInt("mode", value).apply(); changed();
    }
    synchronized void researchState(JSONObject value) throws Exception {
        session.put("research_state", new JSONObject(value.toString())); save(); changed();
    }

    private void changed() {
        main.post(() -> { if (listener != null) listener.run(); });
    }
    private synchronized void status(String text) { status = text; changed(); }
    private synchronized void save() throws IOException { Workspace.atomicWrite(sessionFile(), session.toString()); }
    private File sessionFile() { return new File(getFilesDir(), "sessions/" + session.optString("id") + ".json"); }

    public synchronized File[] sessionFiles() {
        File dir = new File(getFilesDir(), "sessions");
        File[] files = dir.listFiles((d, name) -> name.endsWith(".json"));
        if (files == null) return new File[0];
        Arrays.sort(files, Comparator.comparingLong(File::lastModified).reversed());
        return files;
    }

    public synchronized void newSession() throws Exception {
        if (busy || importing) throw new IOException("请先停止当前任务");
        flushDraft();
        String id = UUID.randomUUID().toString();
        mode = getSharedPreferences("preferences", MODE_PRIVATE).getInt("mode", 2);
        session = new JSONObject().put("id", id).put("title", "新的会话").put("messages", new JSONArray())
                .put("history", new JSONArray()).put("plan", "").put("mode", mode);
        workspace = new Workspace(new File(getFilesDir(), "workspaces/" + id));
        status = "准备就绪"; draft = ""; save(); changed();
    }

    public synchronized void load(File file) throws Exception {
        if (busy || importing) throw new IOException("请先停止当前任务");
        if (!file.getCanonicalFile().getParentFile().equals(new File(getFilesDir(), "sessions").getCanonicalFile())) {
            throw new IOException("会话路径无效");
        }
        flushDraft();
        JSONObject loaded = new JSONObject(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8));
        AgentEngine.repairLegacySession(loaded);
        String id = UUID.fromString(loaded.getString("id")).toString();
        Workspace next = new Workspace(new File(getFilesDir(), "workspaces/" + id));
        if (loaded.optBoolean("running")) {
            loaded.getJSONArray("messages").put(new JSONObject().put("role", "notice")
                    .put("content", "上次任务在应用关闭时中断。已保留记录，返回后可点击“重试上次请求”。"));
            loaded.put("running", false);
            if (loaded.optJSONObject("research_state") != null) {
                ResearchState state = new ResearchState(loaded.getJSONObject("research_state"));
                state.pause("应用关闭时研究中断"); loaded.put("research_state", state.snapshot());
            }
        }
        mode = loaded.optInt("mode", 2);
        session = loaded; workspace = next; status = "已恢复会话"; draft = loaded.optString("draft"); save(); changed();
    }

    public synchronized void deleteSession(File file) throws Exception {
        if(busy || importing)throw new IOException("请先停止当前任务再删除会话");
        File directory=new File(getFilesDir(),"sessions").getCanonicalFile();
        if(!file.getCanonicalFile().getParentFile().equals(directory)||!file.getName().endsWith(".json"))throw new IOException("会话路径无效");
        UUID id=UUID.fromString(file.getName().substring(0,file.getName().length()-5));
        if(!file.getName().equals(id+".json"))throw new IOException("会话标识无效");
        boolean current=id.toString().equals(session.optString("id"));
        if (current) flushDraft();
        SessionDeletion.delete(getFilesDir(),id);
        if(current)newSession();else changed();
    }

    synchronized void message(String role, String content) {
        try {
            JSONObject entry = new JSONObject().put("role", role).put("content", content);
            JSONObject notebook = session.optJSONObject("research_state");
            if (role.equals("assistant") && mode == 2 && notebook != null) entry.put("research_id", notebook.optString("id"));
            session.getJSONArray("messages").put(entry);
            save();
        } catch (Exception e) { status = "保存记录失败，请检查手机存储空间"; }
        changed();
    }

    synchronized void toolMessage(String name, JSONObject args, String result, boolean success) { toolMessage(name, args, result, success, -1); }
    synchronized void toolMessage(String name, JSONObject args, String result, boolean success, long elapsedMs) {
        try { appendTool(name, args, result, success, elapsedMs); save(); }
        catch (Exception e) { status = "保存工具记录失败"; }
        changed();
    }
    private void appendTool(String name, JSONObject args, String result, boolean success, long elapsedMs) throws Exception {
            String target = args.optString("query", args.optString("url", args.optString("path", args.optString("question_id", ""))));
            String label = AgentEngine.toolLabel(name).replace("正在", success ? "已" : "未完成：");
            String detail = result;
            if (success && (name.equals("web_search") || name.equals("web_open") || name.equals("read_file"))) {
                JSONObject page; try { page = new JSONObject(result); } catch (org.json.JSONException plain) { page = new JSONObject().put("text", result); }
                String body = page.optString("text", "");
                detail = page.optString("title", "网页来源") + "\n" + page.optString("url", "")
                        + "\n\n" + body.substring(0, Math.min(body.length(), 1200));
            }
            session.getJSONArray("messages").put(new JSONObject().put("role", "tool")
                    .put("content", label + (target.isEmpty() ? "" : " · " + target))
                    .put("detail", detail.substring(0, Math.min(detail.length(), 4000)))
                    .put("success", success).put("tool_name", name).put("tool_target", target).put("elapsed_ms", elapsedMs));
    }

    public synchronized void start(String text) throws Exception {
        if (busy || importing || text.trim().isEmpty()) return;
        if (session.has("pending_group")) throw new IOException("请先重试上次请求以恢复工具记录，或新建会话");
        try { start(text, createModel(), false); }
        catch (Exception e) { preflightFailed(text, false, e); }
    }

    public synchronized boolean canRetry() { return !busy && !importing && !SessionRecovery.request(session).isEmpty(); }
    public synchronized void retry() throws Exception {
        if (!canRetry()) return;
        String request = SessionRecovery.request(session);
        try { start(request, createModel(), true); } catch (Exception e) { preflightFailed(request, true, e); }
    }
    synchronized void retry(CancellableModel model) throws Exception { if (canRetry()) start(SessionRecovery.request(session), model, true); }
    private void preflightFailed(String text, boolean resuming, Exception error) throws Exception {
        session.put("pending_request", text);
        if (!resuming) { session.put("pending_started", false); message("user", text); draft = ""; flushDraft(); }
        message("notice", AgentEngine.safeError(error)); status("需要重试"); save(); changed();
    }
    synchronized void start(String text, CancellableModel selectedModel) throws Exception { start(text, selectedModel, false); }
    private synchronized void start(String text, CancellableModel selectedModel, boolean resuming) throws Exception {
        if (busy || importing || text.trim().isEmpty()) return;
        if (!resuming && session.has("pending_group")) throw new IOException("请先恢复上次请求");
        if (text.length() > 16_000) throw new IOException("单次输入最多 16,000 字，请分段发送或导入文件");
        session.put("pending_request", text);
        if (!resuming) session.put("pending_started", false);
        ModelGroup selected = settings.selected("chat");
        String identity = selected == null ? "fixture" : selected.id + "|" + selected.endpoint + "|" + selected.model + "|" + selected.transport;
        if (!identity.equals(session.optString("model_identity"))) {
            if (session.has("pending_group")) {
                JSONObject pending = session.getJSONObject("pending_group");
                pending.put("assistant", SessionRecovery.portable(new JSONArray().put(pending.getJSONObject("assistant"))).getJSONObject(0));
            }
            session.put("history", SessionRecovery.portable(session.getJSONArray("history"))).put("model_identity", identity);
        }
        ModelGroup image = settings.selected("image");
        String imageAvailability = settings.imageAvailability();
        imageClient = imageAvailability.startsWith("可用") ? new ImageClient(image, settings.key(image.id)) : null;
        ImageClient taskImages = imageClient;
        client = selectedModel;
        JSONArray previous = new JSONArray(session.getJSONArray("history").toString());
        Workspace taskWorkspace = workspace;
        CancellableModel taskClient = client;
        boolean useResearch = AgentEngine.webEnabled(mode, researchScope());
        boolean preferWeb = mode == 1;
        JSONObject savedResearch = session.optJSONObject("research_state");
        JSONObject pending = session.optJSONObject("pending_group");
        if (resuming && pending != null && pending.has("notebook")) savedResearch = pending.getJSONObject("notebook");
        ResearchState notebook = mode == 2 ? savedResearch != null ? new ResearchState(savedResearch) : new ResearchState(text, researchScope()) : null;
        if (notebook != null) {
            if (savedResearch != null && (!resuming || !session.optBoolean("pending_started", true))) notebook.continueWith(text); else if (pending == null) notebook.resume();
            session.put("research_state", notebook.snapshot());
        }
        if (!resuming) session.put("plan", "");
        session.put("pending_started", true);
        if (session.getJSONArray("messages").length() == 0) session.put("title", text.substring(0, Math.min(text.length(), 28)));
        session.put("running", true);
        if (!resuming || !SessionRecovery.hasLastUser(session.getJSONArray("messages"), text)) message("user", text);
        stopped = false; busy = true; status = "正在连接模型"; if (!resuming) { draft = ""; flushDraft(); }
        save();
        CountDownLatch ready = new CountDownLatch(1); foregroundReady = ready;
        try { startForegroundService(new Intent(this, AgentService.class)); }
        catch (Exception e) { busy = false; session.put("running", false); message("notice", "无法启动任务，请保持应用在前台后重试"); status("需要重试"); save(); return; }
        worker.submit(() -> {
            try {
                // Even an immediately cancelled/failed task must wait for service promotion.
                if (!ready.await(10, TimeUnit.SECONDS)) throw new IOException("任务通知启动超时，请保持应用在前台后重试");
                AgentEngine.Tools tools = new AgentEngine.Tools() {
                    public JSONObject prepare(String name, JSONObject args, ResearchState state) throws Exception {
                        return taskWorkspace.writeIntent(name, args, state);
                    }
                    public AgentEngine.Tools recovering(JSONObject intent) {
                        return (name, args) -> name.equals("write_file")
                                ? taskWorkspace.recoverWrite(args.getString("path"), args.getString("content"), intent) : execute(name, args);
                    }
                    public String imageAvailability() { return imageAvailability; }
                    public String execute(String name, JSONObject args) throws Exception {
                    String result = switch (name) {
                        case "web_search" -> {
                            if (browser == null) throw new IOException("安卓 WebView 不可用，请更新系统浏览器组件");
                            configureSearch();
                            yield browser.search(args.getString("query"));
                        }
                        case "web_open" -> {
                            if (browser == null) throw new IOException("安卓 WebView 不可用，请更新系统浏览器组件");
                            configureSearch();
                            yield browser.read(args.getString("url"), args.optInt("offset", 0));
                        }
                        case "generate_image" -> {
                            if (taskImages == null) throw new IOException(imageAvailability);
                            JSONObject generated = taskImages.generate(args.getString("prompt"), taskWorkspace);
                            synchronized (AgentApp.this) { session.getJSONArray("messages").put(new JSONObject().put("role", "image").put("content", args.getString("prompt")).put("image_path", generated.getString("path"))); save(); }
                            changed(); yield generated.toString();
                        }
                        case "read_file" -> taskWorkspace.readPage(args.getString("path"), args.optInt("offset", 0)).toString();
                        case "search_files" -> taskWorkspace.search(args.getString("query"), args.optString("path", ""), args.optInt("offset", 0)).toString();
                        case "write_file" -> taskWorkspace.write(args.getString("path"), args.getString("content"));
                        case "list_files" -> taskWorkspace.list().toString();
                        case "set_plan" -> {
                            synchronized (AgentApp.this) { session.put("plan", args.getString("plan")); save(); }
                            changed(); yield "计划已更新";
                        }
                        default -> throw new IOException("工具不存在");
                    };
                    return result;
                    }
                };
                if (taskClient instanceof ModelClient httpModel) httpModel.onPreview(value -> { if (!stopped) preview(value); });
                new AgentEngine().run(taskClient, tools, new AgentEngine.Observer() {
                    public void status(String text) { AgentApp.this.status(text); }
                    public void message(String role, String text) { AgentApp.this.message(role, text); }
                    public void checkpoint(JSONArray history) throws Exception {
                        synchronized (AgentApp.this) { session.put("history", new JSONArray(history.toString())); save(); }
                    }
                    public JSONObject pending() throws Exception {
                        synchronized (AgentApp.this) { return pending == null ? null : new JSONObject(pending.toString()); }
                    }
                    public void journal(JSONObject group) throws Exception {
                        synchronized (AgentApp.this) { session.put("pending_group", new JSONObject(group.toString())); save(); }
                    }
                    public void result(JSONObject group, JSONObject state, String name, JSONObject args, String text, boolean success, long ms) throws Exception {
                        synchronized (AgentApp.this) {
                            session.put("pending_group", new JSONObject(group.toString()));
                            if (state != null) session.put("research_state", new JSONObject(state.toString()));
                            appendTool(name, args, text, success, ms); save(); changed();
                        }
                    }
                    public void commitGroup(JSONArray history) throws Exception {
                        synchronized (AgentApp.this) { session.remove("pending_group"); checkpoint(history); }
                    }
                    public void finish(JSONArray history, String text) throws Exception {
                        synchronized (AgentApp.this) {
                            session.put("history", new JSONArray(history.toString()));
                            session.remove("pending_group"); session.remove("pending_request"); session.put("running", false);
                            JSONObject entry = new JSONObject().put("role", "assistant").put("content", text);
                            if (notebook != null) entry.put("research_id", notebook.snapshot().getString("id"));
                            session.getJSONArray("messages").put(entry); save(); changed();
                        }
                    }
                    public boolean cancelled() { return stopped; }
                    public void researchState(JSONObject value) throws Exception { AgentApp.this.researchState(value); }
                }, previous, text, useResearch, notebook, resuming, preferWeb);
            } catch (Exception e) {
                if (notebook != null) try { notebook.pause(stopped ? "用户停止任务" : AgentEngine.safeError(e)); researchState(notebook.snapshot()); } catch (Exception ignored) {}
                if (stopped || e instanceof InterruptedException) {
                    message("notice", "任务已停止。已保存的文件和对话仍可继续使用。"); status("已停止");
                } else { message("notice", AgentEngine.safeError(e)); status("需要重试"); }
            } finally {
                synchronized (this) {
                    stopService(new Intent(this, AgentService.class));
                    busy = false; client = null; imageClient = null; preview("");
                    try { session.put("running", false); save(); } catch (Exception ignored) { status = "保存记录失败"; }
                }
                changed();
            }
        });
        changed();
    }

    private void configureSearch() throws Exception {
        boolean enabled = settings.searchEnabled();
        browser.configureSearch(enabled ? settings.fathom() : null, enabled,
                settings.searchBrowserFallback(), settings.searchExtractFallback());
    }

    public void cancel() {
        stopped = true; preview("");
        CancellableModel active = client;
        if (active != null) active.cancel();
        ImageClient images = imageClient; if (images != null) images.cancel();
        if (browser != null) browser.cancel();
        // The executor stays alive; cancellation is cooperative and saves balanced history.
        status("正在停止…");
    }

    public void testConnection(java.util.function.Consumer<String> callback) {
        if (busy) { callback.accept("请先停止当前任务"); return; }
        worker.execute(() -> {
            String result;
            try {
                CancellableModel probe = createModel();
                JSONObject answer = probe.chat(new JSONArray().put(new JSONObject().put("role", "user").put("content", "Reply with OK only.")), new JSONArray());
                result = "连接成功 · " + (settings.useCodex() ? "本机 Codex CLI · " : "") + settings.model() + "\n" + ModelClient.contentText(answer)
                        + "\n此测试验证普通回答；联网研究还需要模型支持工具调用。";
            } catch (Exception e) { result = AgentEngine.safeError(e); }
            String finalResult = result;
            main.post(() -> callback.accept(finalResult));
        });
    }

    private CancellableModel createModel() throws Exception {
        ModelGroup group = settings.selected("chat");
        if (group == null || !settings.configured()) throw new IOException("请先添加并启用对话模型组");
        return settings.useCodex()
                ? new CodexCliClient(this, settings.endpoint(), settings.key(), settings.model(), settings.effort())
                : new ModelClient(settings.endpoint(), settings.key(), settings.model(), settings.effort(), group.transport.equals("responses"));
    }
}
