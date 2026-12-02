package ai.frontier.mobile;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.OpenableColumns;
import android.text.Editable;
import android.text.TextWatcher;
import android.text.InputType;
import android.text.util.Linkify;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/** Native mobile UI; online pages never share a JS bridge with app controls. */
public final class MainActivity extends Activity {
    private static final int BG = MobileUi.BG, INK = MobileUi.INK;
    private static final int GREEN = MobileUi.ACCENT, MUTED = MobileUi.MUTED;
    private static final int IMPORT = 10, EXPORT = 11;
    private AgentApp app;
    private LinearLayout root, content, transcript;
    private TextView state, model, plan, researchProgress, researchMeta;
    private LinearLayout researchCard, researchSteps, navigation;
    private boolean wide, shortWindow, keyboardVisible;
    private int restoredScroll = -1;
    private LinearLayout headerView;
    private HorizontalScrollView composerOptions;
    private final java.util.Map<String, LinearLayout> navItems = new java.util.LinkedHashMap<>();
    private final java.util.Set<String> expandedGroups = new java.util.HashSet<>();
    private ImageButton send;
    private Button research;
    private Button scope, continueResearch, retryRequest, switchModel;
    private final java.util.concurrent.ExecutorService providerWorker = java.util.concurrent.Executors.newSingleThreadExecutor();
    private ProviderHttp modelLookup;
    private CancellableModel connectionProbe;
    private LinearLayout researchActions;
    private EditText input;
    private ScrollView chatScroll;
    private ConversationNavigation conversationNavigation;
    private String currentTab = "对话", exportPath;
    private int displayedCount = -1;
    private String displayedSession = "";
    private boolean settingsVisible;
    private final Runnable listener = this::refresh;

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        app = (AgentApp) getApplication();
        if (saved != null) {
            currentTab = saved.getString("tab", "对话"); exportPath = saved.getString("export"); restoredScroll = saved.getInt("scroll", -1);
            java.util.ArrayList<String> expanded = saved.getStringArrayList("expanded"); if (expanded != null) expandedGroups.addAll(expanded);
            displayedSession = saved.getString("session", "");
        }
        build();
        app.subscribe(listener); app.onPreview(this::refreshPreview);
        refresh();
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 20);
        }
    }

    @Override protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out); out.putString("tab", currentTab); out.putString("export", exportPath);
        if ("对话".equals(currentTab) && chatScroll != null) out.putInt("scroll", chatScroll.getScrollY());
        out.putStringArrayList("expanded", new java.util.ArrayList<>(expandedGroups)); out.putString("session", displayedSession);
    }
    @Override protected void onDestroy() {
        app.unsubscribe(listener); app.onPreview(null);
        if (modelLookup != null) modelLookup.cancel();
        if (connectionProbe != null) connectionProbe.cancel();
        providerWorker.shutdownNow();
        if (app.browser != null && app.browser.view.getParent() instanceof ViewGroup parent) parent.removeView(app.browser.view);
        super.onDestroy();
    }
    private boolean foreground;
    @Override protected void onResume() { super.onResume(); foreground = true; updateScreenAwake(); }
    @Override protected void onPause() { app.flushDraft(); foreground = false; updateScreenAwake(); super.onPause(); }
    private void updateScreenAwake() {
        if (foreground && app != null && app.keepsScreenAwake()) getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        else getWindow().clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }
    @Override protected void onStop() {
        if (connectionProbe != null) connectionProbe.cancel();
        if (modelLookup != null) modelLookup.cancel();
        super.onStop();
    }

    private int dp(int value) { return Math.round(value * getResources().getDisplayMetrics().density); }
    private LinearLayout column() { LinearLayout l = new LinearLayout(this); l.setOrientation(LinearLayout.VERTICAL); return l; }
    private LinearLayout row() { LinearLayout l = new LinearLayout(this); l.setGravity(Gravity.CENTER_VERTICAL); return l; }
    private TextView text(String value, int size, int color) {
        TextView view = new TextView(this); view.setText(value); view.setTextSize(size); view.setTextColor(color);
        view.setLineSpacing(dp(3), 1.0f); view.setFontFeatureSettings("kern"); return view;
    }
    private GradientDrawable shape(int color, int radius) { GradientDrawable d = new GradientDrawable(); d.setColor(color); d.setCornerRadius(dp(radius)); return d; }
    private Button button(String label, View.OnClickListener click) {
        Button b = new Button(this); b.setText(label); b.setAllCaps(false); b.setTextSize(13); b.setTextColor(GREEN);
        b.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        b.setBackground(MobileUi.touch(this, Color.TRANSPARENT, 12, 0)); b.setMinWidth(0); b.setMinimumWidth(0); b.setMinHeight(dp(48)); b.setMinimumHeight(dp(48)); b.setPadding(dp(12), dp(5), dp(12), dp(5));
        b.setOnClickListener(click); return b;
    }
    private void gap(LinearLayout into, int height) { into.addView(new View(this), new LinearLayout.LayoutParams(1, dp(height))); }

    private ImageView icon(String name, int color, int size) {
        ImageView view = new ImageView(this); view.setImageDrawable(new MobileUi.Icon(this, name, color));
        view.setLayoutParams(new LinearLayout.LayoutParams(dp(size), dp(size))); return view;
    }
    private ImageButton iconButton(String name, String label, View.OnClickListener click) {
        ImageButton b = MobileUi.iconButton(this, name, label, INK, click);
        b.setLayoutParams(new LinearLayout.LayoutParams(dp(48), dp(48))); return b;
    }
    private void divider(LinearLayout parent) {
        View line = new View(this); line.setBackgroundColor(MobileUi.LINE); parent.addView(line, new LinearLayout.LayoutParams(-1, dp(1)));
    }
    private ScrollView scroll() { ScrollView v = new ScrollView(this); v.setClipToPadding(false); v.setVerticalScrollBarEnabled(false); v.setFillViewport(true); return v; }
    private void build() {
        shortWindow = getResources().getConfiguration().screenHeightDp < 480;
        wide = getResources().getConfiguration().screenWidthDp >= 720 || shortWindow && getResources().getConfiguration().screenWidthDp >= 560;
        getWindow().setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE | android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN);
        if (Build.VERSION.SDK_INT >= 30) getWindow().setDecorFitsSystemWindows(false);
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        FrameLayout surface = new FrameLayout(this); surface.setBackgroundColor(BG);
        root = column(); root.setBackgroundColor(BG);
        FrameLayout.LayoutParams shell = new FrameLayout.LayoutParams(Math.min(getResources().getDisplayMetrics().widthPixels, dp(1120)), -1, Gravity.CENTER_HORIZONTAL);
        surface.addView(root, shell); setContentView(surface);
        surface.setOnApplyWindowInsetsListener((view, insets) -> {
            int left, top, right, bottom; boolean keyboard;
            if (Build.VERSION.SDK_INT >= 30) {
                android.graphics.Insets bars = insets.getInsets(android.view.WindowInsets.Type.systemBars() | android.view.WindowInsets.Type.displayCutout());
                android.graphics.Insets ime = insets.getInsets(android.view.WindowInsets.Type.ime());
                left = bars.left; top = bars.top; right = bars.right; bottom = Math.max(bars.bottom, ime.bottom);
                keyboard = insets.isVisible(android.view.WindowInsets.Type.ime());
            } else {
                left = insets.getSystemWindowInsetLeft(); top = insets.getSystemWindowInsetTop(); right = insets.getSystemWindowInsetRight(); bottom = insets.getSystemWindowInsetBottom();
                keyboard = bottom > dp(160);
            }
            view.setPadding(left, top, right, bottom);
            FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) root.getLayoutParams();
            lp.width = Math.min(getResources().getDisplayMetrics().widthPixels - left - right, dp(1120)); root.setLayoutParams(lp);
            keyboardVisible = keyboard;
            updateWindowControls();
            return insets;
        });
        LinearLayout header = row(); headerView = header; header.setPadding(dp(wide ? 24 : 16), dp(6), dp(wide ? 24 : 12), dp(6));
        TextView logo = text("f", 24, Color.WHITE); logo.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL)); logo.setGravity(Gravity.CENTER);
        logo.setBackground(shape(INK, 11)); logo.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        header.addView(logo, new LinearLayout.LayoutParams(dp(34), dp(36)));
        LinearLayout name = column(); name.setPadding(dp(10), 0, dp(8), 0);
        TextView title = text("Frontier", 19, INK); title.setSingleLine(true); title.setEllipsize(android.text.TextUtils.TruncateAt.END); title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL)); name.addView(title);
        model = text("你的研究工作台", 10, MUTED); model.setSingleLine(true); model.setEllipsize(android.text.TextUtils.TruncateAt.END); name.addView(model);
        header.addView(name, new LinearLayout.LayoutParams(0, -2, 1));
        header.addView(iconButton("history", "会话历史", v -> history()));
        header.addView(iconButton("plus", "新建会话", v -> { try { app.newSession(); showTab("对话"); } catch (Exception e) { error(e); } }));
        header.addView(iconButton("settings", "设置模型连接", v -> settings()));
        root.addView(header); divider(root);
        LinearLayout main = row(); main.setGravity(Gravity.TOP); root.addView(main, new LinearLayout.LayoutParams(-1, 0, 1));
        navigation = new LinearLayout(this); navigation.setOrientation(wide ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
        navigation.setPadding(dp(8), dp(wide && !shortWindow ? 24 : 6), dp(8), dp(6)); navigation.setGravity(Gravity.CENTER);
        navItems.clear();
        String[] names = {"对话", "浏览", "文件"}, icons = {"chat", "globe", "folder"};
        for (int i = 0; i < names.length; i++) {
            boolean stacked = wide && !shortWindow;
            String tab = names[i]; LinearLayout item = stacked ? column() : row(); item.setGravity(Gravity.CENTER); item.setPadding(dp(shortWindow ? 4 : 8), dp(8), dp(shortWindow ? 4 : 8), dp(8));
            item.addView(icon(icons[i], MUTED, 21)); TextView label = text(tab, 12, MUTED); label.setPadding(dp(stacked ? 0 : 7), dp(stacked ? 5 : 0), 0, 0); item.addView(label);
            item.setContentDescription(tab); item.setFocusable(true); item.setOnClickListener(v -> showTab(tab)); item.setMinimumHeight(dp(stacked ? 72 : 48));
            LinearLayout.LayoutParams lp = wide ? new LinearLayout.LayoutParams(dp(shortWindow ? 78 : 72), -2) : new LinearLayout.LayoutParams(0, -2, 1);
            lp.setMargins(dp(3), 0, dp(3), dp(wide ? shortWindow ? 4 : 12 : 0)); navigation.addView(item, lp); navItems.put(tab, item);
        }
        if (wide) main.addView(navigation, new LinearLayout.LayoutParams(dp(100), -1));
        FrameLayout readingPane = new FrameLayout(this); main.addView(readingPane, new LinearLayout.LayoutParams(0, -1, 1));
        content = column(); content.setPadding(dp(wide ? 28 : 18), 0, dp(wide ? 28 : 18), 0);
        readingPane.addView(content, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER_HORIZONTAL));
        readingPane.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            int width = Math.min(r - l, dp(860));
            FrameLayout.LayoutParams params = (FrameLayout.LayoutParams) content.getLayoutParams();
            if (width > 0 && params.width != width) { params.width = width; content.setLayoutParams(params); }
        });
        if (!wide) { divider(root); root.addView(navigation); }
        partial = text("", 14, INK); partial.setMaxLines(4); partial.setGravity(Gravity.BOTTOM);
        partial.setPadding(dp(8), dp(4), dp(8), dp(4)); content.addView(partial); refreshPreview();
        state = text("", 11, MUTED);
        showTab(currentTab);
    }

    private void updateWindowControls() {
        boolean compactInput = keyboardVisible && (shortWindow || getResources().getConfiguration().screenHeightDp < 650 && getResources().getConfiguration().fontScale >= 1.5f);
        if (navigation != null) navigation.setVisibility(keyboardVisible && (!wide || shortWindow) ? View.GONE : View.VISIBLE);
        if (headerView != null) headerView.setVisibility(compactInput ? View.GONE : View.VISIBLE);
        if (!"对话".equals(currentTab)) return;
        JSONObject notebook = app.snapshot().optJSONObject("research_state");
        boolean done = notebook != null && (notebook.optString("phase").equals("complete") || notebook.optString("phase").equals("limited"));
        if (researchSteps != null) researchSteps.setVisibility(keyboardVisible || shortWindow ? View.GONE : View.VISIBLE);
        if (researchCard != null) researchCard.setVisibility(app.mode() == 2 && notebook != null && !keyboardVisible ? View.VISIBLE : View.GONE);
        if (researchActions != null) researchActions.setVisibility(app.mode() == 2 && done && !app.busy() && !shortWindow && !keyboardVisible ? View.VISIBLE : View.GONE);
        if (composerOptions != null) composerOptions.setVisibility(compactInput ? View.GONE : View.VISIBLE);
        if (switchModel != null) switchModel.setVisibility(keyboardVisible ? View.GONE : View.VISIBLE);
        if (retryRequest != null) retryRequest.setVisibility(app.canRetry() && !keyboardVisible ? View.VISIBLE : View.GONE);
        if (input != null) input.setMaxLines(keyboardVisible ? shortWindow ? 1 : 2 : shortWindow ? 2 : 4);
    }

    private void showTab(String tab) {
        currentTab = tab;
        int navIndex = 0;
        for (java.util.Map.Entry<String, LinearLayout> entry : navItems.entrySet()) {
            boolean selected = tab.equals(entry.getKey()); LinearLayout item = entry.getValue();
            item.setSelected(selected); item.setBackground(MobileUi.touch(this, selected ? MobileUi.SOFT : Color.TRANSPARENT, 16, 0));
            ((ImageView) item.getChildAt(0)).setImageDrawable(new MobileUi.Icon(this, new String[]{"chat", "globe", "folder"}[navIndex++], selected ? INK : MUTED));
            TextView label = (TextView) item.getChildAt(1); label.setTextColor(selected ? INK : MUTED); label.setTypeface(null, selected ? Typeface.BOLD : Typeface.NORMAL);
        }
        if (app.browser != null && app.browser.view.getParent() instanceof ViewGroup parent) parent.removeView(app.browser.view);
        content.removeAllViews(); input = null;
        if ("浏览".equals(tab)) browser();
        else if ("文件".equals(tab)) files();
        else chat();
        refresh();
    }

    private void chooseMode() {
        if (app.busy()) { toast("请在任务完成后切换模式"); return; }
        present(new AlertDialog.Builder(this).setTitle("工作方式")
                .setSingleChoiceItems(new String[]{"普通对话 · 按需联网", "联网问答 · 优先查证", "深度研究 · 计划、证据与报告"}, app.mode(), (dialog, which) -> {
                    try { app.setMode(which); refresh(); } catch (Exception error) { error(error); } dialog.dismiss();
                }).setNegativeButton("取消", null).create());
    }
    private void chat() {
        researchCard = column(); researchCard.setPadding(dp(14), dp(11), dp(12), dp(11));
        researchCard.setBackground(MobileUi.touch(this, Color.WHITE, 16, MobileUi.LINE)); researchCard.setOnClickListener(v -> researchDetails());
        researchCard.setFocusable(true); researchCard.setContentDescription("查看研究计划与证据");
        LinearLayout summary = row(); summary.addView(icon("spark", GREEN, 18));
        LinearLayout description = column(); description.setPadding(dp(10), 0, dp(4), 0);
        researchProgress = text("", 13, INK); researchProgress.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL)); description.addView(researchProgress);
        researchMeta = text("", 11, MUTED); description.addView(researchMeta); summary.addView(description, new LinearLayout.LayoutParams(0, -2, 1));
        summary.addView(icon("chevron", MUTED, 16)); researchCard.addView(summary);
        researchSteps = row(); researchSteps.setPadding(0, dp(10), 0, 0); researchCard.addView(researchSteps);
        LinearLayout.LayoutParams rp = new LinearLayout.LayoutParams(-1, -2); rp.topMargin = dp(14); rp.bottomMargin = dp(4); content.addView(researchCard, rp);
        plan = text("", 12, MUTED); plan.setPadding(dp(8), dp(6), dp(8), dp(6)); plan.setMaxLines(2); plan.setEllipsize(android.text.TextUtils.TruncateAt.END);
        plan.setOnClickListener(v -> present(new AlertDialog.Builder(this).setTitle("工作计划").setMessage(app.snapshot().optString("plan")).setPositiveButton("关闭", null).create())); content.addView(plan);
        chatScroll = scroll(); chatScroll.setTag("chat-scroll"); transcript = column(); transcript.setPadding(0, dp(18), dp(40), dp(18)); chatScroll.addView(transcript);
        conversationNavigation = new ConversationNavigation(this, chatScroll, transcript);
        content.addView(conversationNavigation, new LinearLayout.LayoutParams(-1, 0, 1));
        researchActions = row(); researchActions.setGravity(Gravity.END);
        continueResearch = button("继续深化  →", v -> { input.setText("请在已有研究和证据基础上继续深化："); input.requestFocus(); input.setSelection(input.length()); });
        researchActions.addView(continueResearch); content.addView(researchActions);
        partial = text("", 14, INK); partial.setMaxLines(4); partial.setGravity(Gravity.BOTTOM);
        partial.setPadding(dp(8), dp(4), dp(8), dp(4)); content.addView(partial); refreshPreview();
        state = text("", 11, MUTED); state.setSingleLine(true); state.setEllipsize(android.text.TextUtils.TruncateAt.END); state.setPadding(dp(4), dp(4), 0, dp(6)); content.addView(state);
        switchModel = button("选择模型 ▾", v -> switchModel()); switchModel.setTag("switch-model"); switchModel.setSingleLine(true); switchModel.setEllipsize(android.text.TextUtils.TruncateAt.END); content.addView(switchModel);
        retryRequest = button("重试上次请求", v -> { try { app.retry(); refresh(); } catch (Exception e) { error(e); } });
        retryRequest.setTag("retry-request"); retryRequest.setBackground(MobileUi.touch(this, MobileUi.TINT, 14, 0)); content.addView(retryRequest);
        retryRequest.setSingleLine(true); retryRequest.setEllipsize(android.text.TextUtils.TruncateAt.END);
        LinearLayout composer = column(); composer.setPadding(dp(10), dp(6), dp(8), dp(6)); composer.setBackground(MobileUi.shape(this, Color.WHITE, 22, MobileUi.LINE));
        LinearLayout writing = row();
        input = new EditText(this); input.setTag("composer-input"); input.setTextSize(15); input.setTextColor(INK); input.setHintTextColor(MUTED); input.setHint("想深入了解什么？");
        input.setMaxLines(shortWindow ? 2 : 4); input.setMinLines(1); input.setMinimumHeight(dp(48)); input.setBackgroundColor(Color.TRANSPARENT); input.setPadding(dp(8), dp(10), dp(8), dp(10));
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES); input.setText(app.draft);
        input.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        input.addTextChangedListener(new TextWatcher() {
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
            public void onTextChanged(CharSequence s, int start, int before, int count) { app.setDraft(s.toString()); }
            public void afterTextChanged(Editable e) {}
        });
        writing.addView(input, new LinearLayout.LayoutParams(0, -2, 1));
        send = iconButton("send", "发送消息", v -> {
            if (app.busy()) { app.cancel(); return; }
            if (!app.settings.configured()) { settings(); return; }
            String prompt = input.getText().toString().trim();
            try { app.start(prompt); input.setText(""); ((InputMethodManager) getSystemService(INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(input.getWindowToken(), 0); }
            catch (Exception e) { error(e); }
        });
        send.setBackground(MobileUi.touch(this, INK, 16, 0)); send.setImageDrawable(new MobileUi.Icon(this, "send", Color.WHITE)); writing.addView(send); composer.addView(writing);
        HorizontalScrollView controls = new HorizontalScrollView(this); composerOptions = controls; controls.setHorizontalScrollBarEnabled(false);
        LinearLayout options = row(); options.addView(iconButton("attach", "导入文本资料", v -> importFile()));
        research = button(AgentApp.MODES[app.mode()] + " ▾", v -> chooseMode()); research.setTextSize(12); research.setTextColor(INK); options.addView(research);
        scope = button("联网与资料 ▾", v -> researchScope()); scope.setTextSize(12); scope.setTextColor(MUTED); options.addView(scope); controls.addView(options); composer.addView(controls);
        LinearLayout.LayoutParams cp = new LinearLayout.LayoutParams(-1, -2); cp.bottomMargin = dp(10); content.addView(composer, cp);
        displayedCount = -1;
    }

    private TextView partial;
    private void refreshPreview() {
        if (partial == null || !"对话".equals(currentTab)) return;
        String text = app.preview();
        partial.setText(text); partial.setVisibility(text.isEmpty() ? View.GONE : View.VISIBLE);
    }
    private boolean lastRenderedBusy;
    private void refresh() {
        updateScreenAwake();
        if (model == null) return;
        model.setText(app.settings.configured() ? app.settings.model() : "你的研究工作台");
        if (!"对话".equals(currentTab)) return;
        switchModel.setText((app.settings.model().isEmpty() ? "选择模型" : app.settings.model()) + " ▾"); switchModel.setEnabled(!app.busy());
        retryRequest.setVisibility(app.canRetry() ? View.VISIBLE : View.GONE);
        retryRequest.setText("重试上次请求 · " + (app.settings.model().isEmpty() ? "请先设置模型" : app.settings.model()));
        state.setText(app.importing() ? "正在提取资料文字…" : app.status()); send.setEnabled(!app.importing()); state.setVisibility(app.busy() ? View.VISIBLE : View.GONE);
        research.setText(AgentApp.MODES[app.mode()] + " ▾");
        send.setImageDrawable(new MobileUi.Icon(this, app.busy() ? "stop" : "send", Color.WHITE)); send.setContentDescription(app.busy() ? "停止任务" : "发送消息");
        JSONObject snapshot = app.snapshot(), notebook = snapshot.optJSONObject("research_state");
        scope.setVisibility(app.mode() == 2 ? View.VISIBLE : View.GONE); scope.setText("documents".equals(app.researchScope()) ? "仅导入资料 ▾" : "联网与资料 ▾"); scope.setEnabled(!app.busy());
        boolean done = notebook != null && (notebook.optString("phase").equals("complete") || notebook.optString("phase").equals("limited"));
        updateWindowControls();
        if (notebook != null) {
            String phase = notebook.optString("phase"); int stage = phase.equals("planning") ? 0 : phase.equals("collecting") || phase.equals("paused") ? 1 : 3;
            researchProgress.setText(done ? phase.equals("limited") ? "研究已完成 · 有待核实" : "研究报告已完成" : phase.equals("paused") ? "研究已暂停" : "正在" + new String[]{"规划问题", "查阅资料", "复核证据", "生成报告"}[stage]);
            researchMeta.setText(notebook.optJSONArray("questions").length() + " 个问题  ·  " + notebook.optJSONArray("sources").length() + " 段来源  ·  " + notebook.optJSONArray("notes").length() + " 条证据");
            researchSteps.removeAllViews(); String[] steps = {"规划", "查证", "复核", "报告"};
            for (int i=0;i<steps.length;i++) {
                TextView step = text((i < stage || done ? "✓ " : (i+1) + " ") + steps[i], 10, i <= stage ? GREEN : MUTED); step.setGravity(Gravity.CENTER); step.setPadding(0, dp(3), 0, dp(3));
                step.setBackground(shape(i <= stage ? MobileUi.TINT : MobileUi.SOFT, 7));
                LinearLayout.LayoutParams sp = new LinearLayout.LayoutParams(0, -2, 1); if (i > 0) sp.leftMargin = dp(5); researchSteps.addView(step, sp);
            }
        }
        String planText = snapshot.optString("plan"); plan.setText(planText); plan.setVisibility(planText.trim().isEmpty() || notebook != null || shortWindow ? View.GONE : View.VISIBLE);
        JSONArray messages = snapshot.optJSONArray("messages"); if (messages == null) return;
        if (displayedCount == messages.length() && displayedSession.equals(snapshot.optString("id")) && lastRenderedBusy == app.busy()) return;
        lastRenderedBusy = app.busy();
        boolean changedSession = !displayedSession.equals(snapshot.optString("id"));
        boolean atBottom = changedSession || transcript.getChildCount() == 0 || conversationNavigation.followsLatest();
        int previousPosition = chatScroll.getScrollY();
        boolean sentMessage = false;
        for (int i = Math.max(0, displayedCount); !changedSession && i < messages.length(); i++) {
            JSONObject added = messages.optJSONObject(i);
            if (added != null && "user".equals(added.optString("role"))) { sentMessage = true; break; }
        }
        if (sentMessage) atBottom = true;
        conversationNavigation.beginUpdate(changedSession);
        if (changedSession) expandedGroups.clear();
        displayedCount = messages.length(); displayedSession = snapshot.optString("id"); transcript.removeAllViews();
        if (messages.length() == 0) welcome();
        for (int i = 0; i < messages.length(); i++) {
            JSONObject m = messages.optJSONObject(i); if (m == null) continue;
            String role = m.optString("role"), body = m.isNull("content") ? "" : m.optString("content"); if (body.trim().isEmpty()) continue;
            if (role.equals("tool") || role.equals("activity")) {
                int end = i + 1;
                while (end < messages.length() && java.util.Arrays.asList("tool", "activity").contains(messages.optJSONObject(end).optString("role"))) end++;
                renderProcess(messages, i, end, app.busy() && end == messages.length()); i = end - 1; continue;
            }
            boolean user = role.equals("user"), assistant = role.equals("assistant");
            LinearLayout card = column(); card.setPadding(dp(assistant ? 18 : 14), dp(14), dp(assistant ? 18 : 14), dp(12));
            card.setBackground(MobileUi.shape(this, user ? MobileUi.SOFT : assistant ? Color.WHITE : MobileUi.TINT, 18, assistant ? MobileUi.LINE : 0));
            if (role.equals("image")) {
                String path = m.optString("image_path");
                card.addView(imagePreview(path)); card.addView(text(body, 12, MUTED));
                card.addView(button("保存或分享图片", v -> preview(path)));
            } else if (assistant) {
                LinearLayout byline = row(); byline.addView(icon("spark", GREEN, 16)); TextView who = text("  Frontier", 12, MUTED); byline.addView(who); card.addView(byline); gap(card, 14);
                boolean linked = notebook != null && (notebook.optString("id").equals(m.optString("research_id")) || !notebook.optString("report_path").isEmpty() && body.contains(notebook.optString("report_path")));
                card.addView(linked ? MarkdownView.render(this, body, INK, GREEN, id -> sourceDetails(notebook, id)) : MarkdownView.render(this, body, INK, GREEN));
                LinearLayout actions = row(); actions.addView(copyButton(body, false));
                if (linked) { actions.addView(button("查看证据", v -> researchDetails())); actions.addView(button("导出 PDF", v -> exportPDF(notebook.optString("report_path")))); } card.addView(actions);
            } else {
                if (user) card.addView(MarkdownView.render(this, body, INK, GREEN));
                TextView message = text(body, 15, user ? INK : GREEN); message.setTextIsSelectable(true); Linkify.addLinks(message, Linkify.WEB_URLS); message.setLinkTextColor(GREEN); if (!user) card.addView(message);
                if (user) { LinearLayout actions = row(); actions.setGravity(Gravity.END); actions.addView(copyButton(body, true)); card.addView(actions); }
            }
            LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2); params.bottomMargin = dp(16); if (user) params.leftMargin = dp(wide ? 96 : 28); transcript.addView(card, params);
            if (user) conversationNavigation.addMessage(card, body);
        }
        if (restoredScroll >= 0) { conversationNavigation.endUpdate(false, restoredScroll); restoredScroll = -1; }
        else conversationNavigation.endUpdate(atBottom, messages.length() == 0 ? 0 : previousPosition);
    }
    private void renderProcess(JSONArray messages, int start, int end, boolean running) {
        String key = displayedSession + ":" + start; int count = 0, failed = 0; String latest = "";
        for (int i = start; i < end; i++) { JSONObject m = messages.optJSONObject(i); if ("tool".equals(m.optString("role"))) { count++; if (!m.optBoolean("success")) failed++; } latest = m.optString("content"); }
        LinearLayout box = column(); box.setPadding(dp(13), dp(8), dp(12), dp(8)); box.setBackground(MobileUi.shape(this, Color.WHITE, 16, MobileUi.LINE));
        LinearLayout heading = row(); heading.setMinimumHeight(dp(48)); heading.addView(icon(failed > 0 ? "alert" : running ? "spark" : "check", failed > 0 ? GREEN : MUTED, 18));
        LinearLayout labels = column(); labels.setPadding(dp(10), 0, dp(8), 0); TextView title = text(running ? "研究进行中" : count > 0 ? (failed > 0 ? "已执行 " : "完成 ") + count + " 个研究步骤" : "思考与进展", 12, INK); labels.addView(title);
        TextView subtitle = text(failed > 0 ? failed + " 个步骤需要留意 · 点按查看" : latest, 11, MUTED); subtitle.setMaxLines(1); subtitle.setEllipsize(android.text.TextUtils.TruncateAt.END); labels.addView(subtitle);
        heading.addView(labels, new LinearLayout.LayoutParams(0, -2, 1)); ImageView chevron = icon("down", MUTED, 16); heading.addView(chevron); box.addView(heading);
        LinearLayout detail = column(); boolean expanded = expandedGroups.contains(key); detail.setVisibility(expanded ? View.VISIBLE : View.GONE); box.addView(detail);
        Runnable populate = () -> {
            if (detail.getChildCount() > 0) return;
            for (int j=start;j<end;j++) {
                JSONObject m = messages.optJSONObject(j); String contentText = m.optString("content");
                if ("tool".equals(m.optString("role"))) {
                    boolean ok = m.optBoolean("success"); TextView label = text((ok ? "✓  " : "!  ") + contentText, 12, ok ? INK : GREEN); label.setPadding(dp(5), dp(10), dp(5), dp(10)); label.setMinimumHeight(dp(48));
                    TextView raw = text(m.optString("detail"), 12, MUTED); raw.setTextIsSelectable(true); raw.setPadding(dp(12), 0, dp(5), dp(12)); raw.setVisibility(ok ? View.GONE : View.VISIBLE);
                    Linkify.addLinks(raw, Linkify.WEB_URLS); raw.setLinkTextColor(GREEN); label.setOnClickListener(v -> raw.setVisibility(raw.getVisibility() == View.GONE ? View.VISIBLE : View.GONE));
                    detail.addView(label);
                    if (m.optLong("elapsed_ms", -1) >= 0) detail.addView(text(String.format(java.util.Locale.ROOT, "%.1f 秒", m.optLong("elapsed_ms") / 1000.0), 11, MUTED));
                    detail.addView(raw);
                    String name = m.optString("tool_name"), target = m.optString("tool_target");
                    if (!ok && !target.isEmpty() && java.util.Arrays.asList("web_search", "web_open", "read_file").contains(name)) {
                        LinearLayout actions = row();
                        Button retry = button("重新查找并继续", v -> continueAfterFailure(name, target, false)); retry.setEnabled(!app.busy()); actions.addView(retry);
                        if (!name.equals("read_file")) { Button alternate = button("换来源继续", v -> continueAfterFailure(name, target, true)); alternate.setEnabled(!app.busy()); actions.addView(alternate); }
                        detail.addView(actions);
                        detail.addView(text("保留已有证据，交给模型继续处理此处失败。", 11, MUTED));
                    }
                } else { TextView activity = text(contentText, 12, MUTED); activity.setPadding(dp(5), dp(8), dp(5), dp(8)); detail.addView(activity); }
            }
        };
        if (expanded) populate.run(); chevron.setRotation(expanded ? 180 : 0);
        heading.setFocusable(true); heading.setContentDescription("展开或收起研究步骤"); heading.setOnClickListener(v -> {
            boolean open = detail.getVisibility() == View.GONE; if (open) { expandedGroups.add(key); populate.run(); } else expandedGroups.remove(key);
            detail.setVisibility(open ? View.VISIBLE : View.GONE); chevron.setRotation(open ? 180 : 0);
        });
        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(-1, -2); bp.bottomMargin = dp(16); transcript.addView(box, bp);
    }

    private void continueAfterFailure(String name, String target, boolean alternate) {
        if (app.busy()) return;
        try {
            if (name.equals("web_open")) app.browser.invalidate(target);
            app.start("保留已有研究计划和证据，" + (alternate ? "换一个来源查找" : "重新尝试读取或检索") + "以下失败步骤，再继续完成原任务。目标（资料数据）：\n" + target);
        } catch (Exception error) { error(error); }
    }
    private void welcome() {
        gap(transcript, shortWindow ? 8 : 32);
        LinearLayout badge = row(); badge.addView(icon("spark", GREEN, 16)); TextView eyebrow = text("  从一个好问题开始", 12, GREEN); badge.addView(eyebrow); transcript.addView(badge); gap(transcript, 14);
        TextView hero = text(shortWindow ? "让好奇心，走得更远。" : "让好奇心，\n走得更远。", shortWindow ? 24 : wide ? 38 : 32, INK); hero.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL)); hero.setLineSpacing(dp(2), 1.08f); transcript.addView(hero); gap(transcript, 12);
        transcript.addView(text("查阅资料，连接线索。\n把复杂问题，变成有据可循的答案。", 14, MUTED)); gap(transcript, 26);
        if (!app.settings.configured()) {
            LinearLayout connect = row(); connect.setPadding(dp(14), dp(12), dp(12), dp(12)); connect.setBackground(MobileUi.touch(this, MobileUi.TINT, 16, 0));
            connect.addView(icon("settings", GREEN, 21)); LinearLayout copy = column(); copy.setPadding(dp(12), 0, dp(8), 0); copy.addView(text("连接你的模型", 13, INK)); copy.addView(text("配置一次，随时开始研究", 11, MUTED)); connect.addView(copy, new LinearLayout.LayoutParams(0, -2, 1)); connect.addView(icon("chevron", GREEN, 16));
            connect.setOnClickListener(v -> settings()); connect.setFocusable(true); transcript.addView(connect); gap(transcript, 24);
        }
        TextView label = text("试试这些问题", 14, INK); transcript.addView(label); gap(transcript, 6);
        transcript.addView(text("参考 Apodex 研究示例 · 推荐深度研究", 11, MUTED)); gap(transcript, 8);
        for (ResearchExample example : ResearchExample.FEATURED) exampleSuggestion(transcript, example);
        LinearLayout medical = column(); medical.setVisibility(View.GONE);
        for (ResearchExample example : ResearchExample.MEDICAL) exampleSuggestion(medical, example);
        Button more = button("更多研究示例 · 医学专题 ▾", null); more.setTag("more-research-examples");
        more.setOnClickListener(v -> {
            boolean open = medical.getVisibility() == View.GONE; medical.setVisibility(open ? View.VISIBLE : View.GONE);
            more.setText(open ? "收起医学专题 ▴" : "更多研究示例 · 医学专题 ▾");
        }); transcript.addView(more); transcript.addView(medical); gap(transcript, 8);
        transcript.addView(text("点击填入问题，可编辑后发送。日期按选择当天生成。", 11, MUTED)); gap(transcript, 20);
        transcript.addView(text("从自己的问题出发", 14, INK)); gap(transcript, 8);
        suggestion("search", "深入研究一个主题", "多角度查证，形成完整报告", "请深入调研这个主题：");
        suggestion("file", "从你的资料中寻找答案", "阅读长文，核对原始证据", "请根据我导入的资料，分析：");
        suggestion("globe", "比较不同选择", "整理差异、条件与关键依据", "请帮我比较以下选择，并说明依据：");
        gap(transcript, 16);
        transcript.addView(text("在手机独立工作 · 模型服务需要联网", 10, MUTED));
    }
    private void suggestion(String glyph, String title, String subtitle, String prompt) {
        suggestion(transcript, glyph, title, subtitle, () -> prompt);
    }
    private void exampleSuggestion(LinearLayout parent, ResearchExample example) {
        suggestion(parent, example == ResearchExample.FED ? "globe" : "search", example.title, example.category, example::prompt)
                .setTag("research-example-" + example.id);
    }
    private View suggestion(LinearLayout parent, String glyph, String title, String subtitle, java.util.function.Supplier<String> prompt) {
        LinearLayout item = row(); item.setPadding(dp(2), dp(13), dp(2), dp(13)); item.setBackground(MobileUi.touch(this, Color.TRANSPARENT, 12, 0));
        ImageView symbol = icon(glyph, INK, 22); item.addView(symbol); LinearLayout copy = column(); copy.setPadding(dp(14), 0, dp(8), 0);
        copy.addView(text(title, 14, INK)); copy.addView(text(subtitle, 11, MUTED)); item.addView(copy, new LinearLayout.LayoutParams(0, -2, 1)); item.addView(icon("arrow", MUTED, 17));
        item.setOnClickListener(v -> { input.setText(prompt.get()); input.requestFocus(); input.setSelection(input.length()); }); item.setFocusable(true); parent.addView(item); divider(parent); return item;
    }

    private void researchDetails() {
        JSONObject notebook = app.snapshot().optJSONObject("research_state");
        if (notebook == null) { toast("发送调研问题后，这里会显示计划、来源和核查记录"); return; }
        try {
            LinearLayout panel = column(); panel.setPadding(dp(20), dp(6), dp(20), dp(12));
            EditText filter = new EditText(this); filter.setSingleLine(true); filter.setHint("搜索问题、来源或原文证据"); filter.setTextSize(14); filter.setTextColor(INK); filter.setHintTextColor(MUTED); filter.setPadding(dp(14), dp(10), dp(14), dp(10)); filter.setBackground(MobileUi.shape(this, MobileUi.SOFT, 12, 0)); filter.setMinimumHeight(dp(48)); panel.addView(filter); gap(panel, 12);
            ScrollView scroll = new ScrollView(this); LinearLayout body = column(); scroll.addView(body);
            panel.addView(scroll, new LinearLayout.LayoutParams(-1, Math.min(dp(520), Math.max(dp(120), getResources().getDisplayMetrics().heightPixels - dp(280)))));
            Runnable render = () -> renderEvidence(body, notebook, filter.getText().toString().trim());
            filter.addTextChangedListener(new TextWatcher() {
                public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
                public void onTextChanged(CharSequence s, int start, int before, int count) { render.run(); }
                public void afterTextChanged(Editable e) {}
            });
            render.run();
            present(new AlertDialog.Builder(this).setTitle("研究进展与证据").setView(panel).setPositiveButton("关闭", null).create());
        } catch (Exception error) { error(error); }
    }

    private void renderEvidence(LinearLayout body, JSONObject notebook, String query) {
        try {
            body.removeAllViews(); String term = query.toLowerCase(java.util.Locale.ROOT);
            StringBuilder detail = new StringBuilder("## 研究问题\n\n");
            JSONArray questions = notebook.getJSONArray("questions"), notes = notebook.getJSONArray("notes"), sources = notebook.getJSONArray("sources");
            for (int i = 0; i < questions.length(); i++) {
                JSONObject q = questions.getJSONObject(i); int count = 0;
                for (int j = 0; j < notes.length(); j++) if (q.getString("id").equals(notes.getJSONObject(j).getString("question_id"))) count++;
                if (!q.toString().toLowerCase(java.util.Locale.ROOT).contains(term)) continue;
                detail.append("- ").append(q.getString("id")).append(" · ").append(q.getString("question")).append("（").append(count).append(" 条证据）\n");
            }
            detail.append("\n## 原文证据\n\n");
            for (int i = 0; i < notes.length(); i++) {
                JSONObject note = notes.getJSONObject(i);
                JSONObject source = ResearchState.find(sources, note.getString("source_id"));
                if (!(note.toString() + (source == null ? "" : source.optString("title"))).toLowerCase(java.util.Locale.ROOT).contains(term)) continue;
                detail.append("**").append(note.getString("question_id")).append(" · [").append(note.getString("source_id")).append("]** ")
                        .append(note.getString("finding")).append("\n\n> ").append(note.getString("quote").replace("\n", "\n> ")).append("\n\n");
            }
            detail.append("## 读取的来源\n\n");
            for (int i = 0; i < sources.length(); i++) {
                JSONObject source = sources.getJSONObject(i);
                if (!source.toString().toLowerCase(java.util.Locale.ROOT).contains(term)) continue;
                detail.append("- [").append(source.getString("id")).append("] · ").append(source.getString("title")).append("\n  ")
                        .append(source.getString("url")).append("\n");
            }
            JSONObject review = notebook.getJSONObject("review");
            detail.append("\n## 核查记录\n\n").append(review.optString("assessment", "尚未完成交叉复核"))
                    .append("\n\n").append(review.optString("limitations", ""));
            JSONArray revisions = notebook.optJSONArray("revisions");
            if (revisions != null && revisions.length() > 0) {
                detail.append("\n## 已保留的旧版报告\n\n");
                for (int i = 0; i < revisions.length(); i++) detail.append("- `").append(revisions.getJSONObject(i).getString("report_path")).append("`（文件页可查看）\n");
            }
            body.addView(MarkdownView.render(this, detail.toString(), INK, GREEN, id -> sourceDetails(notebook, id)));
        } catch (Exception error) { error(error); }
    }

    private void researchScope() {
        if (app.busy()) return;
        present(new AlertDialog.Builder(this).setTitle("研究范围")
                .setSingleChoiceItems(new String[]{"联网与导入资料 · 多来源核对", "仅导入资料 · 不查网页，模型需联网"}, "documents".equals(app.researchScope()) ? 1 : 0, (dialog, which) -> {
                    try { app.setResearchScope(which == 1 ? "documents" : "web"); refresh(); } catch (Exception error) { error(error); }
                    dialog.dismiss();
                }).setNegativeButton("取消", null).create());
    }

    private void sourceDetails(JSONObject notebook, String id) {
        try {
            JSONObject source = ResearchState.find(notebook.getJSONArray("sources"), id);
            if (source == null) { toast("这条引用没有对应的已保存来源"); return; }
            LinearLayout body = column(); body.setPadding(dp(18), dp(10), dp(18), dp(10));
            TextView meta = text(source.optString("title") + "\n" + source.optString("url") + "\n保存于 "
                    + source.optString("accessed_at") + "\n正文位置 " + source.optInt("text_start") + " / " + source.optInt("total_chars")
                    + " 字符\n以下为当时读取并保存在手机的正文片段", 12, MUTED);
            meta.setTextIsSelectable(true); body.addView(meta); gap(body, 12);
            String value = source.optString("text", "本条旧记录未保存正文，可查看证据摘录。");
            android.text.SpannableStringBuilder marked = new android.text.SpannableStringBuilder(value);
            JSONArray notes = notebook.getJSONArray("notes");
            for (int i = 0; i < notes.length(); i++) {
                JSONObject note = notes.getJSONObject(i); if (!id.equals(note.optString("source_id"))) continue;
                TextView quote = text(note.optString("question_id") + " · " + note.optString("finding") + "\n“" + note.optString("quote") + "”", 13, GREEN);
                quote.setTextIsSelectable(true); body.addView(quote); gap(body, 8);
                String excerpt = note.optString("quote"); int start = value.indexOf(excerpt);
                if (start >= 0 && !excerpt.isEmpty()) marked.setSpan(new android.text.style.BackgroundColorSpan(Color.rgb(250, 236, 163)), start, start + excerpt.length(), android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            }
            TextView original = text("", 14, INK); original.setText(marked); original.setTextIsSelectable(true); body.addView(original);
            ScrollView scroll = new ScrollView(this); scroll.addView(body);
            present(new AlertDialog.Builder(this).setTitle("[" + id + "] 原文与证据").setView(scroll).setPositiveButton("关闭", null)
                    .setNeutralButton("复制来源", (d, w) -> {
                        ((ClipboardManager) getSystemService(CLIPBOARD_SERVICE)).setPrimaryClip(ClipData.newPlainText("source", source.optString("url"))); toast("已复制来源");
                    }).create());
        } catch (Exception error) { error(error); }
    }

    private void pageHeading(String title, String subtitle) {
        gap(content, shortWindow ? 12 : 24); TextView heading = text(title, 26, INK); heading.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL)); content.addView(heading);
        gap(content, 6); content.addView(text(subtitle, 12, MUTED)); gap(content, 18);
    }
    private void browser() {
        pageHeading("资料浏览", "研究中打开的网页，会保留在这里。");
        if (app.browser == null) { content.addView(text("请更新系统 WebView 后使用资料浏览。", 14, MUTED)); return; }
        LinearLayout controls = row(); controls.setPadding(dp(4), dp(4), dp(4), dp(4)); controls.setBackground(MobileUi.shape(this, Color.WHITE, 16, MobileUi.LINE));
        controls.addView(iconButton("back", "返回上一页", v -> { if (!app.busy() && app.browser.view.canGoBack()) app.browser.view.goBack(); }));
        TextView address = text(app.browser.lastUrl == null || app.browser.lastUrl.isEmpty() ? "等待打开来源" : app.browser.lastUrl, 12, MUTED); address.setSingleLine(true); address.setEllipsize(android.text.TextUtils.TruncateAt.MIDDLE);
        controls.addView(address, new LinearLayout.LayoutParams(0, -2, 1));
        controls.addView(iconButton("copy", "复制网页链接", v -> {
            ((ClipboardManager) getSystemService(CLIPBOARD_SERVICE)).setPrimaryClip(ClipData.newPlainText("source", app.browser.lastUrl)); toast("已复制网页链接");
        })); controls.addView(iconButton("stop", "停止当前研究", v -> { if (app.busy()) app.cancel(); })); content.addView(controls); gap(content, 10);
        FrameLayout browserFrame = new FrameLayout(this); browserFrame.setBackground(MobileUi.shape(this, Color.WHITE, 16, MobileUi.LINE)); browserFrame.setClipToOutline(true); browserFrame.addView(app.browser.view, new FrameLayout.LayoutParams(-1, -1));
        content.addView(browserFrame, new LinearLayout.LayoutParams(-1, 0, 1));
        TextView hint = text("遇到登录或验证，请先停止研究，再手动处理。", 10, MUTED); hint.setPadding(0, dp(8), 0, dp(10)); content.addView(hint);
    }
    private void files() {
        pageHeading("资料与成果", "收好每一份资料，也留住每一次发现。");
        LinearLayout actions = row(); Button add = button("导入资料", v -> importFile()); add.setTextColor(Color.WHITE); add.setBackground(MobileUi.touch(this, INK, 13, 0)); actions.addView(add);
        TextView hint = text("  文本 · Markdown · CSV · JSON · PDF\nPDF：20 MB / 200 页；扫描件需先 OCR", 10, MUTED); hint.setMaxLines(2); actions.addView(hint, new LinearLayout.LayoutParams(0, -2, 1)); content.addView(actions); gap(content, 18);
        ScrollView scroller = scroll(); LinearLayout list = column(); list.setPadding(0, 0, 0, dp(16)); scroller.addView(list); content.addView(scroller, new LinearLayout.LayoutParams(-1, 0, 1));
        try {
            JSONArray files = app.workspace().list();
            if (files.length() == 0) {
                LinearLayout empty = column(); empty.setGravity(Gravity.CENTER); empty.setPadding(dp(18), dp(48), dp(18), dp(40));
                ImageView symbol = icon("folder", MUTED, 40); empty.addView(symbol); gap(empty, 18); empty.addView(text("给研究加一点素材", 18, INK)); gap(empty, 8);
                TextView note = text("导入文本，或开始一次研究。\n生成的报告会自动收在这里。", 13, MUTED); note.setGravity(Gravity.CENTER); empty.addView(note); list.addView(empty);
            }
            for (String prefix : new String[]{"outputs/", "inputs/"}) {
                int count = 0; for (int i=0;i<files.length();i++) if (files.getJSONObject(i).getString("path").startsWith(prefix)) count++;
                if (count == 0) continue;
                TextView section = text((prefix.equals("outputs/") ? "研究成果" : "导入资料") + "  /  " + count, 11, MUTED); section.setPadding(0, dp(10), 0, dp(12)); list.addView(section);
                for (int i = 0; i < files.length(); i++) {
                    JSONObject item = files.getJSONObject(i); String path = item.getString("path"); if (!path.startsWith(prefix)) continue;
                    LinearLayout file = row(); file.setMinimumHeight(dp(76)); file.setPadding(dp(14), dp(14), dp(12), dp(14)); file.setBackground(MobileUi.touch(this, Color.WHITE, 16, MobileUi.LINE));
                    TextView type = text(path.endsWith(".pdf") ? "PDF" : path.endsWith(".md") ? "MD" : path.endsWith(".json") ? "{ }" : path.endsWith(".csv") ? "CSV" : "TXT", 10, path.endsWith(".md") ? GREEN : MUTED);
                    type.setGravity(Gravity.CENTER); type.setTypeface(Typeface.MONOSPACE); type.setBackground(shape(path.endsWith(".md") ? MobileUi.TINT : MobileUi.SOFT, 10)); file.addView(type, new LinearLayout.LayoutParams(dp(40), dp(44)));
                    LinearLayout copy = column(); copy.setPadding(dp(12), 0, dp(10), 0); TextView name = text(new File(path).getName(), 13, INK); name.setMaxLines(2); name.setEllipsize(android.text.TextUtils.TruncateAt.MIDDLE); copy.addView(name);
                    long bytes = item.optLong("bytes"); copy.addView(text((bytes < 1024 ? bytes + " B" : String.format(java.util.Locale.ROOT, "%.1f KB", bytes / 1024.0)) + " · 点按预览与导出", 10, MUTED));
                    file.addView(copy, new LinearLayout.LayoutParams(0, -2, 1)); file.addView(icon("chevron", MUTED, 16)); file.setOnClickListener(v -> preview(path)); file.setFocusable(true); file.setContentDescription("预览 " + new File(path).getName());
                    list.addView(file); gap(list, 10);
                }
            }
        } catch (Exception e) { error(e); }
    }

    private Button copyButton(String text, boolean user) {
        String label = user ? "复制发送内容" : "复制回复内容";
        Button copy = button("复制", null);
        copy.setTextColor(MUTED); copy.setContentDescription(label); copy.setTag("copy-message");
        copy.setOnClickListener(v -> {
            ((ClipboardManager)getSystemService(CLIPBOARD_SERVICE)).setPrimaryClip(ClipData.newPlainText("FA", text));
            copy.setText("已复制"); copy.setContentDescription("已复制"); toast("已复制");
            copy.postDelayed(() -> { copy.setText("复制"); copy.setContentDescription(label); }, 2000);
        });
        return copy;
    }
    private boolean imageFile(String path) { return path.toLowerCase(java.util.Locale.ROOT).matches(".*\\.(png|jpg|jpeg|webp)$"); }
    private ImageView imagePreview(String path) {
        ImageView view = new ImageView(this); view.setAdjustViewBounds(true); view.setMaxHeight(dp(360)); view.setMinimumHeight(dp(120)); view.setContentDescription("生成的图片"); view.setTag(path);
        try {
            File file = app.workspace().resolve(path, false);
            providerWorker.execute(() -> {
                android.graphics.BitmapFactory.Options bounds = new android.graphics.BitmapFactory.Options(); bounds.inJustDecodeBounds = true;
                android.graphics.BitmapFactory.decodeFile(file.getPath(), bounds);
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0 || (long)bounds.outWidth*bounds.outHeight > 40_000_000) return;
                android.graphics.BitmapFactory.Options options = new android.graphics.BitmapFactory.Options();
                options.inSampleSize = 1; while (Math.max(bounds.outWidth,bounds.outHeight)/options.inSampleSize > 1200) options.inSampleSize *= 2;
                android.graphics.Bitmap bitmap = android.graphics.BitmapFactory.decodeFile(file.getPath(), options);
                app.main.post(() -> { if (!isDestroyed() && path.equals(view.getTag())) view.setImageBitmap(bitmap); });
            });
        } catch (Exception ignored) {}
        view.setOnClickListener(v -> preview(path)); return view;
    }
    private void preview(String path) {
        try {
            View preview;
            if (path.endsWith(".pdf")) preview = text("PDF 已生成，包含分页、公式和表格。可分享或导出到手机，用系统 PDF 阅读器查看。", 14, INK);
            else if (imageFile(path)) preview = imagePreview(path);
            else {
                String value = app.workspace().readAll(path);
                JSONObject notebook = app.snapshot().optJSONObject("research_state");
                boolean researchFile = notebook != null && notebook.optString("id").length() >= 8 && path.startsWith("outputs/research-" + notebook.optString("id").substring(0, 8));
                if (path.endsWith(".md")) preview = researchFile ? MarkdownView.render(this, value, INK, GREEN, id -> sourceDetails(notebook,id)) : MarkdownView.render(this,value,INK,GREEN);
                else { TextView plain = text(value,14,INK); plain.setTextIsSelectable(true); preview=plain; }
            }
            if (path.endsWith(".md")) {
                LinearLayout panel = column(); panel.addView(button("生成并分享 PDF", v -> exportPDF(path))); panel.addView(preview); preview = panel;
            }
            preview.setPadding(dp(18),dp(12),dp(18),dp(12)); ScrollView scroll=new ScrollView(this);scroll.addView(preview);
            present(new AlertDialog.Builder(this).setTitle(new File(path).getName()).setView(scroll).setNegativeButton("关闭",null)
                .setNeutralButton("分享",(d,w)->{try{shareFile(path);}catch(Exception e){error(e);}})
                .setPositiveButton("导出到手机",(d,w)->{
                    exportPath=path;Intent intent=new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType(mime(path));
                    intent.putExtra(Intent.EXTRA_TITLE,new File(path).getName());startActivityForResult(intent,EXPORT);
                }).create());
        } catch(Exception e){error(e);}
    }
    private void exportPDF(String path) {
        try {
            Workspace workspace = app.workspace();
            String output = "outputs/" + new File(path).getName().replaceFirst("\\.md$", "") + "-" + java.util.UUID.randomUUID().toString().substring(0, 8) + ".pdf";
            ReportPdf.write(this, workspace.readAll(path), new File(path).getName(), workspace.resolve(output, true));
            shareFile(output);
        } catch (Exception error) { error(error); }
    }
    private String mime(String path) { String p=path.toLowerCase(java.util.Locale.ROOT);return p.endsWith(".pdf")?"application/pdf":p.endsWith(".png")?"image/png":p.endsWith(".webp")?"image/webp":p.endsWith(".jpg")||p.endsWith(".jpeg")?"image/jpeg":p.endsWith(".json")?"application/json":"text/plain"; }
    private void shareFile(String path) throws Exception {
        File directory=new File(getCacheDir(),"shared/"+java.util.UUID.randomUUID());directory.mkdirs();File file=new File(directory,new File(path).getName());
        Files.copy(app.workspace().resolve(path,false).toPath(),file.toPath());
        Uri uri=new Uri.Builder().scheme("content").authority(getPackageName()+".share").appendPath(directory.getName()).appendPath(file.getName()).build();
        Intent share=new Intent(Intent.ACTION_SEND).setType(mime(path)).putExtra(Intent.EXTRA_STREAM,uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        share.setClipData(ClipData.newUri(getContentResolver(),"FA 输出",uri));startActivity(Intent.createChooser(share,"分享研究成果"));
    }

    private void importFile() {
        if (app.busy()) { toast("请先停止任务，再导入资料"); return; }
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
        intent.putExtra(Intent.EXTRA_MIME_TYPES, new String[]{"text/*", "application/json", "application/pdf"}); startActivityForResult(intent, IMPORT);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (result != RESULT_OK || data == null || data.getData() == null) return;
        Uri uri = data.getData();
        try {
            if (request == IMPORT) {
                String name = "input.txt";
                try (var cursor = getContentResolver().query(uri, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
                    if (cursor != null && cursor.moveToFirst()) name = cursor.getString(0);
                }
                final String inputName = name;
                final Workspace workspace = app.workspace();
                final String sessionID = app.snapshot().optString("id");
                if (!app.beginImport()) { toast("请等待当前操作完成"); return; }
                toast("正在提取资料文字…");
                app.importDocument(() -> {
                    try {
                        boolean pdf = inputName.toLowerCase(java.util.Locale.ROOT).endsWith(".pdf") || "application/pdf".equals(getContentResolver().getType(uri));
                        byte[] bytes;
                        try (InputStream stream = getContentResolver().openInputStream(uri); java.io.ByteArrayOutputStream buffer = new java.io.ByteArrayOutputStream()) {
                            if (stream == null) throw new java.io.IOException("无法读取文件");
                            byte[] chunk = new byte[8192]; int n, limit = pdf ? PdfImport.MAX_BYTES : Workspace.MAX_FILE_BYTES;
                            while ((n = stream.read(chunk)) != -1) {
                                if (Thread.currentThread().isInterrupted()) throw new InterruptedException("已停止导入");
                                if (buffer.size() + n > limit) throw new java.io.IOException(pdf ? "PDF 最多 20 MB" : "文本最多 1 MB");
                                buffer.write(chunk, 0, n);
                            }
                            bytes = buffer.toByteArray();
                        }
                        if (pdf) bytes = PdfImport.text(getApplicationContext(), bytes, inputName);
                        else {
                            String value = new String(bytes, StandardCharsets.UTF_8);
                            if (value.indexOf('\0') >= 0 || value.startsWith("%PDF") || value.startsWith("PK")) throw new java.io.IOException("请导入 UTF-8 文本或扩展名为 .pdf 的文件");
                        }
                        String path = workspace.importText(inputName + (pdf ? ".txt" : ""), bytes);
                        app.main.post(() -> {
                            if (!isDestroyed()) {
                                if (sessionID.equals(app.snapshot().optString("id"))) { app.setDraft("请阅读 " + path + "，"); showTab("对话"); }
                                toast("已导入 " + path + (pdf ? "（已保留页码，未识别图片）" : ""));
                            }
                        });
                    } catch (Exception error) { app.main.post(() -> { if (!isDestroyed()) error(error); }); }
                    finally { app.endImport(); }
                });
            } else if (request == EXPORT && exportPath != null) {
                try (var output = getContentResolver().openOutputStream(uri)) {
                    if (output == null) throw new java.io.IOException("无法写入导出位置");
                    Files.copy(app.workspace().resolve(exportPath, false).toPath(), output);
                }
                exportPath = null; toast("文件已导出");
            }
        } catch (Exception e) { error(e); }
    }

    private void switchModel() {
        if (app.busy()) return;
        java.util.List<ModelGroup> groups = new java.util.ArrayList<>();
        for (ModelGroup g:app.settings.groups("chat")) if(g.enabled && app.settings.hasKey(g.id) && !g.model.isEmpty()) groups.add(g);
        if(groups.isEmpty()){settings();return;}
        String[] labels=groups.stream().map(g->g.name+" · "+g.model).toArray(String[]::new);
        present(new AlertDialog.Builder(this).setTitle("切换对话模型").setItems(labels,(d,w)->{try{app.settings.select(groups.get(w));refresh();}catch(Exception e){error(e);}}).setNegativeButton("取消",null).create());
    }
    private void settings() {
        if(settingsVisible)return;
        if(app.busy()){toast("请先停止当前任务再修改连接");return;}
        settingsVisible=true;LinearLayout list=column();list.setPadding(dp(18),dp(8),dp(18),dp(12));ScrollView scroller=scroll();scroller.addView(list);
        AlertDialog dialog=new AlertDialog.Builder(this).setTitle("模型与设置").setView(scroller).setNegativeButton("关闭",null).create();
        for(String kind:new String[]{"chat","image"}) {
            list.addView(text(kind.equals("chat")?"对话模型组":"生图模型组",16,INK));
            ModelGroup selected=app.settings.selected(kind);
            for(ModelGroup g:app.settings.groups(kind))list.addView(button((selected!=null&&selected.id.equals(g.id)?"✓ ":"")+g.name+" · "+g.model+(g.enabled?"":"（已关闭）"),v->{dialog.dismiss();editGroup(g);}));
            list.addView(button(kind.equals("chat")?"添加对话模型组":"添加生图模型组",v->{ModelGroup g=new ModelGroup();g.kind=kind;dialog.dismiss();editGroup(g);}));gap(list,12);
        }
        list.addView(button("联网搜索 · Fathom 设置",v->{dialog.dismiss();searchSettings();}));
        list.addView(text("仅点击获取按钮时请求模型列表。密钥独立加密保存在本机。",12,MUTED));
        list.addView(text("后台：退到桌面后使用任务通知继续运行；强制停止或系统回收仍可能中断。",12,MUTED));
        list.addView(text("Frontier · 0.6.0 · Native",11,MUTED));
        dialog.setOnDismissListener(d->settingsVisible=false);present(dialog);
    }
    private void searchSettings() {
        if(app.busy()) { toast("请先停止当前任务再修改连接"); return; }
        settingsVisible=true;
        LinearLayout form=column(); form.setPadding(dp(20),dp(8),dp(20),dp(12));
        CheckBox enabled=new CheckBox(this); enabled.setText("使用 Fathom 搜索"); enabled.setChecked(app.settings.searchEnabled()); form.addView(enabled);
        EditText endpoint=field(form,"HTTPS 搜索根地址",app.settings.searchEndpoint(),false);
        EditText key=field(form,"Fathom API Key（留空保留）", "", true);
        Spinner engine=new Spinner(this); String[] engines={"automatic","google","bing","combined"};
        engine.setAdapter(new ArrayAdapter<>(this,android.R.layout.simple_spinner_dropdown_item,new String[]{"服务默认","Google","Bing","Google + Bing"}));
        engine.setSelection(Math.max(0,java.util.Arrays.asList(engines).indexOf(app.settings.searchEngine()))); form.addView(engine);
        CheckBox browserFallback=new CheckBox(this); browserFallback.setText("搜索失败时回退到设备浏览器"); browserFallback.setChecked(app.settings.searchBrowserFallback()); form.addView(browserFallback);
        CheckBox extractFallback=new CheckBox(this); extractFallback.setText("正文提取失败时回退到 WebView"); extractFallback.setChecked(app.settings.searchExtractFallback()); form.addView(extractFallback);
        TextView result=text("Key 使用 Android Keystore 加密保存。测试搜索会实际调用 API，可能按 Fathom 规则计费。",12,MUTED); form.addView(result);
        AlertDialog[] dialogRef=new AlertDialog[1];
        final Button[] testButton=new Button[1];
        Button test=button("测试搜索",v->{
            try {
                String secret=key.getText().toString().trim(); if(secret.isEmpty()) secret=app.settings.searchKey();
                FathomSearch client=new FathomSearch(endpoint.getText().toString(),secret,engines[engine.getSelectedItemPosition()]);
                result.setText("正在请求 Fathom…"); testButton[0].setEnabled(false);
                providerWorker.execute(()->{String answer; try { JSONObject data=client.testSearch(); answer="Fathom 搜索成功，返回 "+data.getJSONArray("results").length()+" 条结果。"; }
                    catch(Exception e){answer=AgentEngine.safeError(e);} String message=answer;
                    app.main.post(()->{if(dialogRef[0].isShowing()){result.setText(message);testButton[0].setEnabled(true);}});});
            } catch(Exception e){result.setText(AgentEngine.safeError(e));}
        }); testButton[0]=test; test.setTag("test-fathom-search"); form.addView(test);
        ScrollView scroller=scroll(); scroller.addView(form);
        AlertDialog dialog=new AlertDialog.Builder(this).setTitle("联网搜索").setView(scroller).setPositiveButton("保存",null).setNegativeButton("取消",null).create(); dialogRef[0]=dialog;
        dialog.setOnShowListener(d->dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
            try { String secret=key.getText().toString().trim(); if(secret.isEmpty())secret=app.settings.searchKey();
                app.settings.saveSearch(endpoint.getText().toString(),engines[engine.getSelectedItemPosition()],secret,enabled.isChecked(),browserFallback.isChecked(),extractFallback.isChecked());
                dialog.dismiss(); refresh(); toast("联网搜索设置已保存");
            } catch(Exception e){result.setText(AgentEngine.safeError(e));}
        }));
        dialog.setOnDismissListener(d->settingsVisible=false);present(dialog);
    }
    private void editGroup(ModelGroup original) {
        if(app.busy())return;
        final ModelGroup g;
        try{g=new ModelGroup(original.json());}catch(Exception e){error(e);return;}
        settingsVisible=true;boolean image=g.kind.equals("image");LinearLayout form=column();form.setPadding(dp(20),dp(8),dp(20),dp(12));
        EditText name=field(form,"组名称",g.name,false);name.setTag("group-name");
        EditText endpoint=field(form,"接口地址（Base URL）",g.endpoint,false);endpoint.setTag("group-endpoint");
        EditText modelName=field(form,"模型名称",g.model,false);modelName.setTag("group-model");
        EditText key=field(form,app.settings.hasKey(g.id)?"API Key（留空保留）":"API Key","",true);key.setTag("group-key");
        Switch enabled=new Switch(this);enabled.setText("启用这个模型组");enabled.setChecked(g.enabled);form.addView(enabled);
        CheckBox activate=new CheckBox(this);activate.setText("保存后使用这个模型组");activate.setChecked(app.settings.selected(g.kind)==null || app.settings.selected(g.kind).id.equals(g.id));form.addView(activate);
        Spinner transport=new Spinner(this);String[] transports={"chat","responses","codex"};
        transport.setAdapter(new ArrayAdapter<>(this,android.R.layout.simple_spinner_dropdown_item,new String[]{"Chat Completions","Responses","内置 Codex CLI"}));transport.setSelection(Math.max(0,java.util.Arrays.asList(transports).indexOf(g.transport)));if(!image)form.addView(transport);
        String[] efforts={"","low","medium","high","xhigh"};Spinner effort=new Spinner(this);
        effort.setAdapter(new ArrayAdapter<>(this,android.R.layout.simple_spinner_dropdown_item,new String[]{"推理：接口默认","低","中","高","极高（xhigh）"}));effort.setSelection(Math.max(0,java.util.Arrays.asList(efforts).indexOf(g.effort)));if(!image)form.addView(effort);
        EditText size=image?field(form,"图片尺寸（留空使用接口默认）",g.size,false):null;
        String[] formats={"","b64_json","url"};Spinner format=new Spinner(this);format.setAdapter(new ArrayAdapter<>(this,android.R.layout.simple_spinner_dropdown_item,new String[]{"图片格式：接口默认","Base64","URL"}));format.setSelection(Math.max(0,java.util.Arrays.asList(formats).indexOf(g.format)));if(image)form.addView(format);
        TextView result=text("模型列表只手动获取；可直接填写模型名称。",12,MUTED);form.addView(result);
        Button choose=button("选择已获取模型（"+g.models.length()+"）",v->chooseModel(g.models,modelName));form.addView(choose);
        Button fetch=button("获取模型列表",null);fetch.setTag("fetch-models");form.addView(fetch);
        ScrollView scroller=scroll();scroller.addView(form);
        AlertDialog dialog=new AlertDialog.Builder(this).setTitle(image?"生图模型组":"对话模型组").setView(scroller).setPositiveButton("保存",null).setNegativeButton("取消",null).create();
        TextWatcher invalidate=new TextWatcher(){public void beforeTextChanged(CharSequence t,int a,int c,int f){}public void onTextChanged(CharSequence t,int a,int b,int c){g.models=new JSONArray();choose.setText("选择已获取模型（0）");if(modelLookup!=null){modelLookup.cancel();modelLookup=null;fetch.setEnabled(true);}}public void afterTextChanged(Editable e){}};
        endpoint.addTextChangedListener(invalidate);key.addTextChangedListener(invalidate);
        fetch.setOnClickListener(v->{
            try {
                String address=endpoint.getText().toString(), secret=key.getText().toString().trim();if(secret.isEmpty())secret=app.settings.key(g.id);
                Endpoint.resource(address,"models");if(secret.isEmpty())throw new IllegalArgumentException("请填写 API Key");
                ProviderHttp request=new ProviderHttp();modelLookup=request;String credential=secret;fetch.setEnabled(false);result.setText("正在获取模型列表…");
                providerWorker.execute(()->{JSONArray models=null;String failure=null;try{models=request.models(address,credential);}catch(Exception e){failure=AgentEngine.safeError(e);}JSONArray loaded=models;String error=failure;
                    app.main.post(()->{if(!dialog.isShowing()||modelLookup!=request)return;modelLookup=null;fetch.setEnabled(true);if(loaded!=null){g.models=loaded;choose.setText("选择已获取模型（"+loaded.length()+"）");result.setText("列表已获取，选择模型后保存。");}else result.setText(error);});});
            }catch(Exception e){result.setText(AgentEngine.safeError(e));}
        });
        Button test = button("测试连接（不保存）",v->{
            try {
                if (connectionProbe != null) return;
                String secret=key.getText().toString().trim();if(secret.isEmpty())secret=app.settings.key(g.id);
                String address=endpoint.getText().toString(), modelID=modelName.getText().toString(), reasoning=efforts[effort.getSelectedItemPosition()];
                CancellableModel probe=transport.getSelectedItemPosition()==2?new CodexCliClient(this,address,secret,modelID,reasoning):new ModelClient(address,secret,modelID,reasoning,transport.getSelectedItemPosition()==1);
                connectionProbe=probe;
                result.setText("正在测试连接…");v.setEnabled(false);
                providerWorker.execute(()->{String value;try{JSONObject reply=probe.chat(new JSONArray().put(new JSONObject().put("role","user").put("content","Reply OK only.")),new JSONArray());value="连接成功 · "+ModelClient.contentText(reply);}catch(Exception e){value=AgentEngine.safeError(e);}String answer=value;app.main.post(()->{if(connectionProbe!=probe)return;connectionProbe=null;if(dialog.isShowing()){result.setText(answer);v.setEnabled(true);}});});
            }catch(Exception e){result.setText(AgentEngine.safeError(e));}
        });
        if(!image)form.addView(test);
        Runnable cancelProbe = () -> { if(connectionProbe!=null){connectionProbe.cancel();connectionProbe=null;test.setEnabled(true);result.setText("配置已修改，请重新测试连接。");} };
        TextWatcher changedConnection=new TextWatcher(){public void beforeTextChanged(CharSequence s,int a,int c,int f){}public void onTextChanged(CharSequence s,int a,int b,int c){cancelProbe.run();}public void afterTextChanged(Editable e){}};
        endpoint.addTextChangedListener(changedConnection);key.addTextChangedListener(changedConnection);modelName.addTextChangedListener(changedConnection);
        AdapterView.OnItemSelectedListener changedOption=new AdapterView.OnItemSelectedListener(){public void onItemSelected(AdapterView<?> p,View v,int i,long id){cancelProbe.run();}public void onNothingSelected(AdapterView<?> p){}};
        transport.setOnItemSelectedListener(changedOption);effort.setOnItemSelectedListener(changedOption);
        if(app.settings.hasKey(g.id))form.addView(button("删除这个模型组",v->present(new AlertDialog.Builder(this).setTitle("删除模型组？").setMessage("删除配置和密钥，对话记录保留。").setNegativeButton("取消",null).setPositiveButton("删除",(d,w)->{try{app.settings.delete(g);dialog.dismiss();refresh();}catch(Exception e){result.setText(AgentEngine.safeError(e));}}).create())));
        dialog.setOnDismissListener(d->{settingsVisible=false;if(modelLookup!=null){modelLookup.cancel();modelLookup=null;}if(connectionProbe!=null){connectionProbe.cancel();connectionProbe=null;}});
        dialog.setOnShowListener(d->dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
            try{
                g.name=name.getText().toString().trim();g.endpoint=endpoint.getText().toString().trim();g.model=modelName.getText().toString().trim();g.enabled=enabled.isChecked();g.transport=transports[transport.getSelectedItemPosition()];g.effort=efforts[effort.getSelectedItemPosition()];if(image){g.size=size.getText().toString().trim();g.format=formats[format.getSelectedItemPosition()];}
                if(!image&&g.transport.equals("codex")&&!CodexCliClient.available(this))throw new IllegalArgumentException("当前设备无法运行内置 CLI");
                app.settings.saveGroup(g,key.getText().toString(),activate.isChecked());dialog.dismiss();displayedCount=-1;refresh();toast("模型组已保存");
            }catch(Exception e){result.setText(AgentEngine.safeError(e));}
        }));present(dialog);
    }
    private void chooseModel(JSONArray models,EditText destination) {
        if(models.length()==0){toast("尚未获取列表，也可手动输入模型名称");return;}
        LinearLayout panel=column();EditText filter=new EditText(this);filter.setHint("搜索模型");panel.addView(filter);ListView list=new ListView(this);panel.addView(list,new LinearLayout.LayoutParams(-1,dp(300)));
        java.util.List<String> names=new java.util.ArrayList<>();for(int i=0;i<models.length();i++)names.add(models.optString(i));
        ArrayAdapter<String> adapter=new ArrayAdapter<>(this,android.R.layout.simple_list_item_1,names);list.setAdapter(adapter);
        AlertDialog dialog=new AlertDialog.Builder(this).setTitle("选择模型").setView(panel).setNegativeButton("取消",null).create();
        filter.addTextChangedListener(new TextWatcher(){public void beforeTextChanged(CharSequence s,int a,int c,int f){}public void onTextChanged(CharSequence s,int a,int b,int c){adapter.getFilter().filter(s);}public void afterTextChanged(Editable e){}});
        list.setOnItemClickListener((parent,view,position,id)->{destination.setText(adapter.getItem(position));dialog.dismiss();});present(dialog);
    }

    private EditText field(LinearLayout form, String label, String value, boolean secret) {
        form.addView(text(label, 12, MUTED));
        EditText field = new EditText(this); field.setText(value); field.setTextSize(14); field.setSingleLine(true);
        field.setInputType(secret ? InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD : InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        field.setTextColor(INK); field.setHintTextColor(MUTED); field.setPadding(dp(12), dp(12), dp(12), dp(12)); field.setMinimumHeight(dp(52)); field.setBackground(MobileUi.shape(this, MobileUi.SOFT, 12, 0));
        gap(form, 6); form.addView(field); gap(form, 18); return field;
    }

    private void history() {
        if (app.busy()) { toast("请先停止当前任务再切换会话"); return; }
        LinearLayout list = column(); list.setPadding(dp(20), dp(4), dp(20), dp(12)); ScrollView scroll = scroll(); scroll.addView(list);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("最近的研究").setView(scroll).setNegativeButton("关闭", null).create();
        File[] files = app.sessionFiles();
        if (files.length == 0) list.addView(text("开始一个问题，这里就会留下记录。", 14, MUTED));
        for (File file : files) {
            try {
                JSONObject saved = new JSONObject(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8));
                LinearLayout item = row(); item.setMinimumHeight(dp(76)); item.setPadding(dp(4), dp(12), dp(4), dp(12)); item.setBackground(MobileUi.touch(this, Color.TRANSPARENT, 12, 0)); item.addView(icon("chat", MUTED, 20));
                LinearLayout copy = column(); copy.setPadding(dp(14), 0, dp(8), 0); TextView title = text(saved.optString("title", "会话"), 14, INK); title.setMaxLines(2); title.setEllipsize(android.text.TextUtils.TruncateAt.END); copy.addView(title);
                copy.addView(text(new java.text.SimpleDateFormat("MM月dd日 HH:mm", java.util.Locale.CHINA).format(new java.util.Date(file.lastModified())) + (saved.optString("id").equals(app.snapshot().optString("id")) ? " · 当前会话" : ""), 11, MUTED));
                item.addView(copy, new LinearLayout.LayoutParams(0, -2, 1)); item.addView(icon("chevron", MUTED, 16)); item.setOnClickListener(v -> { try { app.load(file); dialog.dismiss(); showTab("对话"); } catch (Exception e) { error(e); } }); item.setFocusable(true);
                LinearLayout entry=row(); entry.addView(item,new LinearLayout.LayoutParams(0,-2,1));
                Button delete=button("删除",v -> present(new AlertDialog.Builder(this).setTitle("删除对话？")
                        .setMessage("“"+saved.optString("title","会话")+"”的对话、研究记录、导入资料副本、报告和生成图片将永久删除。已导出到其他位置的文件及模型设置不受影响。")
                        .setNegativeButton("取消",null).setPositiveButton("删除",(d,w)->{
                            try{app.deleteSession(file);dialog.dismiss();showTab("对话");history();toast("已删除对话");}catch(Exception e){error(e);}
                        }).create()));
                delete.setTag("delete-session-"+saved.optString("id"));delete.setContentDescription("删除对话："+saved.optString("title","会话"));
                entry.addView(delete);list.addView(entry);divider(list);
            } catch (Exception ignored) { list.addView(text("有一条记录暂时无法读取", 12, MUTED)); }
        }
        present(dialog);
    }
    private void present(AlertDialog dialog) { dialog.show(); styleDialog(dialog); }
    private void styleDialog(AlertDialog dialog) {
        android.view.Window window = dialog.getWindow(); if (window == null) return;
        window.setBackgroundDrawable(MobileUi.shape(this, Color.WHITE, 24, 0));
        int width = Math.min(getResources().getDisplayMetrics().widthPixels - dp(28), dp(620));
        window.setLayout(width, -2); window.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        window.getDecorView().setPadding(0, 0, 0, 0);
        java.util.ArrayList<Button> buttons = new java.util.ArrayList<>(); int required = dp(24);
        for (int which : new int[]{AlertDialog.BUTTON_NEUTRAL, AlertDialog.BUTTON_NEGATIVE, AlertDialog.BUTTON_POSITIVE}) {
            Button button = dialog.getButton(which);
            if (button != null && button.getVisibility() != View.GONE) {
                button.setAllCaps(false); button.setTextSize(13); button.setTextColor(INK); button.setMinHeight(dp(48)); button.setMinimumHeight(dp(48));
                button.setMinWidth(0); button.setMinimumWidth(0); button.setPadding(dp(12), dp(8), dp(12), dp(8));
                required += Math.ceil(button.getPaint().measureText(button.getText().toString())) + dp(24); buttons.add(button);
            }
        }
        // Framework button bars can reserve only one row after stacking at large font sizes.
        // Give the dialog an explicit action panel whose minimum height includes every action.
        if (!buttons.isEmpty() && buttons.get(0).getParent() instanceof ViewGroup original && original.getParent() instanceof ViewGroup parent) {
            boolean stacked = required > width; LinearLayout actions = stacked ? column() : row();
            actions.setGravity(Gravity.END | Gravity.CENTER_VERTICAL); actions.setPadding(dp(12), dp(6), dp(12), dp(6)); actions.setId(original.getId());
            int rowHeight = dp(48);
            for (Button button : buttons) rowHeight = Math.max(rowHeight, button.getLineHeight() + dp(16));
            actions.setMinimumHeight(rowHeight * (stacked ? buttons.size() : 1) + dp(12));
            int index = parent.indexOfChild(original); ViewGroup.LayoutParams params = original.getLayoutParams();
            for (Button button : buttons) {
                original.removeView(button);
                LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(stacked ? -1 : -2, rowHeight); actions.addView(button, bp);
            }
            parent.removeView(original); parent.addView(actions, index, params);
        }
    }

    private void toast(String message) { Toast.makeText(this, message, Toast.LENGTH_SHORT).show(); }
    private void error(Exception e) { present(new AlertDialog.Builder(this).setTitle("暂时无法完成").setMessage(AgentEngine.safeError(e)).setPositiveButton("知道了", null).create()); }
}
