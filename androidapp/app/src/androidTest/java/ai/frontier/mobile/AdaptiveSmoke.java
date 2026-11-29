package ai.frontier.mobile;

import android.app.*;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Rect;
import android.os.Bundle;
import android.view.*;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import org.json.*;
import java.io.*;
import java.lang.reflect.Field;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.atomic.AtomicReference;

/** Exercises real layout, IME and recreation at display/font sizes selected by test-ui.py. */
public final class AdaptiveSmoke extends Instrumentation {
    private MainActivity activity;
    private AgentApp app;
    private String label;
    private int checks;
    private final AtomicReference<Activity> resumed = new AtomicReference<>();
    @Override public void onCreate(Bundle args) { super.onCreate(args); label = args.getString("case", "screen"); start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            app = (AgentApp) activity.getApplication();
            File captures = new File(app.getFilesDir(), "ui-checks/" + label);
            File[] previousCaptures = captures.listFiles(); if (previousCaptures != null) for (File file : previousCaptures) file.delete();
            app.registerActivityLifecycleCallbacks(new Application.ActivityLifecycleCallbacks() {
                public void onActivityResumed(Activity a) { resumed.set(a); }
                public void onActivityCreated(Activity a, Bundle b) {} public void onActivityStarted(Activity a) {}
                public void onActivityPaused(Activity a) {} public void onActivityStopped(Activity a) {}
                public void onActivitySaveInstanceState(Activity a, Bundle b) {} public void onActivityDestroyed(Activity a) {}
            });
            ui(() -> { find("新建会话").performClick(); app.setMode(2); }); settle();
            checkVisible("send"); checkVisible("input");
            ui(() -> { for (String name : new String[]{"会话历史", "新建会话", "设置模型连接", "对话", "浏览", "文件"}) visible(find(name), name); });
            ui(() -> require(((ScrollView) field("chatScroll")).getScrollY() == 0, "empty welcome starts at top"));
            capture("home");
            ui(() -> {
                EditText editor = (EditText) field("input"); editor.setText("旋转后保留这段草稿"); editor.requestFocus();
                ((InputMethodManager) activity.getSystemService(Activity.INPUT_METHOD_SERVICE)).showSoftInput(editor, InputMethodManager.SHOW_IMPLICIT);
            });
            awaitKeyboard(true); checkVisible("send"); checkVisible("input"); capture("keyboard");
            // Very shallow landscape can only fit the editor above a tall third-party IME.
            ui(() -> { if (!(boolean) field("shortWindow")) require(((ScrollView) field("chatScroll")).getHeight() > dp(20), "reading space remains above IME"); });
            sendKeyDownUpSync(KeyEvent.KEYCODE_BACK); awaitKeyboard(false);
            ui(() -> visible((View) field("navigation"), "navigation restores after keyboard"));

            String report = "## 让资料成为可靠的答案\n\n这是界面验收示例，展示报告排版与引用交互。证据见 [S1]。\n\n"
                    + "| 设备 | 阅读体验 | 交互方式 |\n| --- | --- | --- |\n| 小屏手机 | 自动换行 | 底部导航 |\n| 平板 | 居中阅读 | 侧栏导航 |\n\n"
                    + "> 研究中的不确定性，也应该清晰呈现。\n\n"
                    + "### 进一步分析\n\n" + "段落之间留出呼吸感，让长报告更容易阅读。**关键结论**与原文引用保持清楚。\n\n".repeat(12);
            ui(() -> {
                JSONObject notebook = new ResearchState("界面验收", "documents").snapshot().put("phase", "complete");
                notebook.getJSONArray("questions").put(new JSONObject().put("id", "Q1").put("question", "不同屏幕如何阅读报告？"));
                notebook.getJSONArray("sources").put(new JSONObject().put("id", "S1").put("title", "界面验收资料")
                        .put("url", "inputs/界面资料.txt").put("text", "不同屏幕应保留完整的输入和阅读区域。").put("accessed_at", "2026-11-29"));
                notebook.getJSONArray("notes").put(new JSONObject().put("question_id", "Q1").put("source_id", "S1")
                        .put("finding", "输入区域保持可用").put("quote", "完整的输入和阅读区域"));
                app.researchState(notebook);
                app.workspace().importText("界面资料.txt", "不同屏幕应保留完整的输入和阅读区域。".getBytes(StandardCharsets.UTF_8));
                app.workspace().write("outputs/界面验收报告.md", report);
                app.message("user", "让研究报告在手机和平板上都方便阅读。");
                app.toolMessage("list_files", new JSONObject(), "已读取导入资料", true);
                app.toolMessage("web_search", new JSONObject().put("query", "界面测试"), "模拟错误说明：请检查网络后重试", false);
                app.message("assistant", report);
            }); settle();
            ui(() -> { ((ScrollView) field("chatScroll")).scrollTo(0, 0); }); settle();
            capture("report");
            ui(() -> {
                View group = find("展开或收起研究步骤"); group.performClick();
                require(findText(root(), "模拟错误说明：请检查网络后重试") != null, "process expands to show error details");
                group.performClick();
                find("查看研究计划与证据").performClick();
            }); settle();
            accessible("关闭"); capture("evidence");
            AccessibilityNodeInfo search = editNode(getUiAutomation().getRootInActiveWindow()); require(search != null, "evidence search input");
            Rect searchBounds = new Rect(); search.getBoundsInScreen(searchBounds);
            long now = android.os.SystemClock.uptimeMillis();
            getUiAutomation().injectInputEvent(MotionEvent.obtain(now, now, MotionEvent.ACTION_DOWN, searchBounds.centerX(), searchBounds.centerY(), 0), true);
            getUiAutomation().injectInputEvent(MotionEvent.obtain(now, now + 50, MotionEvent.ACTION_UP, searchBounds.centerX(), searchBounds.centerY(), 0), true);
            Thread.sleep(500); accessible("关闭"); capture("evidence-keyboard");
            sendKeyDownUpSync(KeyEvent.KEYCODE_BACK); settle(); sendKeyDownUpSync(KeyEvent.KEYCODE_BACK); settle();
            ui(() -> {
                TextView citation = citation(root()); require(citation != null, "report citation is clickable");
                android.text.Spanned body = (android.text.Spanned) citation.getText();
                body.getSpans(0, body.length(), android.text.style.ClickableSpan.class)[0].onClick(citation);
            }); settle(); accessible("关闭"); accessible("复制来源"); capture("source");
            sendKeyDownUpSync(KeyEvent.KEYCODE_BACK); settle();

            ui(() -> {
                ((ScrollView) field("chatScroll")).scrollTo(0, dp(250)); find("展开或收起研究步骤").performClick();
            }); settle();
            final int[] position = new int[1]; ui(() -> position[0] = ((ScrollView) field("chatScroll")).getScrollY());
            recreate();
            ui(() -> {
                require(((EditText) field("input")).getText().toString().equals("旋转后保留这段草稿"), "draft survives recreation");
                require(Math.abs(((ScrollView) field("chatScroll")).getScrollY() - position[0]) < dp(3), "reading position survives recreation");
                require(!((java.util.Set<?>) field("expandedGroups")).isEmpty(), "expanded process survives recreation");
                find("文件").performClick();
            }); settle(); capture("files");
            recreate();
            ui(() -> { require(field("currentTab").equals("文件"), "selected tab survives recreation"); visible(find("文件"), "files navigation"); find("设置模型连接").performClick(); }); settle();
            accessible("取消"); accessible("保存"); accessible("保存并测试"); capture("settings");
            sendKeyDownUpSync(KeyEvent.KEYCODE_BACK); settle();
            ui(() -> find("对话").performClick()); settle();
            ui(() -> {
                EditText editor = (EditText) field("input"); editor.requestFocus();
                ((InputMethodManager) activity.getSystemService(Activity.INPUT_METHOD_SERVICE)).showSoftInput(editor, InputMethodManager.SHOW_IMPLICIT);
            }); awaitKeyboard(true); checkVisible("send"); checkVisible("input");
            sendKeyDownUpSync(KeyEvent.KEYCODE_BACK); awaitKeyboard(false);
            ui(() -> { if (!(boolean) field("shortWindow")) visible((View) field("researchActions"), "continue action restores after keyboard"); });
            if (label.equals("phone")) {
                recreate(() -> activity.setRequestedOrientation(android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE));
                ui(() -> {
                    require(activity.getResources().getConfiguration().orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE, "actual landscape rotation");
                    require(((EditText) field("input")).getText().toString().equals("旋转后保留这段草稿"), "draft survives rotation");
                    visible((View) field("send"), "rotated send"); visible(find("文件"), "rotated navigation");
                }); capture("rotated");
                recreate(() -> activity.setRequestedOrientation(android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT));
                ui(() -> require(activity.getResources().getConfiguration().orientation == android.content.res.Configuration.ORIENTATION_PORTRAIT, "portrait rotation restored"));
            }
            result.putString("stream", "PASS: Adaptive UI " + label + " (" + checks + " checks)\n");
            result.putInt("checks", checks); finish(Activity.RESULT_OK, result);
        } catch (Throwable e) {
            try { capture("failure"); } catch (Throwable ignored) {}
            result.putString("stream", "FAIL: " + label + ": " + e.getClass().getSimpleName() + ": " + e.getMessage() + "\n");
            finish(Activity.RESULT_CANCELED, result);
        }
    }
    private void recreate() throws Exception {
        recreate(() -> activity.recreate());
    }
    private void recreate(Work trigger) throws Exception {
        MainActivity previous = activity; resumed.set(null); ui(trigger);
        long limit = System.currentTimeMillis() + 6000;
        while ((resumed.get() == null || resumed.get() == previous) && System.currentTimeMillis() < limit) Thread.sleep(50);
        require(resumed.get() instanceof MainActivity && resumed.get() != previous, "activity recreated");
        activity = (MainActivity) resumed.get(); settle();
    }
    private View root() { return activity.getWindow().getDecorView(); }
    private Object field(String name) throws Exception { Field f = MainActivity.class.getDeclaredField(name); f.setAccessible(true); return f.get(activity); }
    private int dp(int n) { return Math.round(n * activity.getResources().getDisplayMetrics().density); }
    private void require(boolean value, String message) { checks++; if (!value) throw new AssertionError(message); }
    private void visible(View v, String name) {
        Rect r = new Rect(); require(v != null && v.isShown() && v.getGlobalVisibleRect(r) && r.width() >= v.getWidth() - 1 && r.height() >= v.getHeight() - 1 && r.width() > 0 && r.height() > 0, name + " clipped or invisible");
        Rect frame = new Rect(); root().getWindowVisibleDisplayFrame(frame);
        require(frame.contains(r), name + " outside usable window: " + r + " / " + frame);
    }
    private void checkVisible(String field) throws Exception { ui(() -> visible((View) field(field), field)); }
    private View find(String description) { View result = find(root(), description); require(result != null, "missing control: " + description); return result; }
    private static View find(View v, String description) {
        if (description.contentEquals(v.getContentDescription() == null ? "" : v.getContentDescription())) return v;
        if (v instanceof android.view.ViewGroup group) for (int i=0;i<group.getChildCount();i++) { View found = find(group.getChildAt(i), description); if (found != null) return found; }
        return null;
    }
    private static View findText(View v, String content) {
        if (v instanceof TextView t && t.getText().toString().contains(content)) return v;
        if (v instanceof android.view.ViewGroup group) for (int i=0;i<group.getChildCount();i++) { View found = findText(group.getChildAt(i), content); if (found != null) return found; }
        return null;
    }
    private static TextView citation(View v) {
        if (v instanceof TextView t && t.getText() instanceof android.text.Spanned s && s.getSpans(0,s.length(),android.text.style.ClickableSpan.class).length > 0) return t;
        if (v instanceof android.view.ViewGroup group) for (int i=0;i<group.getChildCount();i++) { TextView found = citation(group.getChildAt(i)); if (found != null) return found; }
        return null;
    }
    private void accessible(String label) {
        AccessibilityNodeInfo window = getUiAutomation().getRootInActiveWindow();
        require(window != null, "active dialog available");
        Rect screen = new Rect(); window.getBoundsInScreen(screen);
        boolean found = false;
        for (AccessibilityNodeInfo n : window.findAccessibilityNodeInfosByText(label)) {
            Rect bounds = new Rect(); n.getBoundsInScreen(bounds);
            if (label.contentEquals(n.getText() == null ? "" : n.getText()) && n.isVisibleToUser() && screen.contains(bounds) && bounds.height() >= dp(40)) found = true;
        }
        require(found, "dialog action unreachable: " + label);
    }
    private static AccessibilityNodeInfo editNode(AccessibilityNodeInfo node) {
        if (node == null) return null;
        if ("android.widget.EditText".contentEquals(node.getClassName())) return node;
        for (int i=0;i<node.getChildCount();i++) { AccessibilityNodeInfo found = editNode(node.getChild(i)); if (found != null) return found; }
        return null;
    }
    private void awaitKeyboard(boolean visible) throws Exception {
        long limit = System.currentTimeMillis() + 5000; boolean[] state = new boolean[1];
        do { ui(() -> state[0] = root().getRootWindowInsets().isVisible(WindowInsets.Type.ime())); if (state[0] == visible) break; Thread.sleep(80); } while (System.currentTimeMillis() < limit);
        require(state[0] == visible, "keyboard visibility " + visible); settle();
    }
    private void capture(String step) throws Exception {
        Bitmap screenshot = getUiAutomation().takeScreenshot(); require(screenshot != null, "screenshot " + step);
        File dir = new File(app.getFilesDir(), "ui-checks/" + label); dir.mkdirs();
        try (FileOutputStream out = new FileOutputStream(new File(dir, step + ".png"))) { screenshot.compress(Bitmap.CompressFormat.PNG, 100, out); } screenshot.recycle();
    }
    private interface Work { void run() throws Exception; }
    private void ui(Work work) throws Exception {
        AtomicReference<Throwable> error = new AtomicReference<>(); runOnMainSync(() -> { try { work.run(); } catch (Throwable e) { error.set(e); } });
        if (error.get() != null) throw new Exception(error.get().getMessage(), error.get());
    }
    private void settle() throws Exception { waitForIdleSync(); Thread.sleep(250); }
}
