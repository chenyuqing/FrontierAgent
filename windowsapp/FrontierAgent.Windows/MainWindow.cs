using System.ComponentModel;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;
using FrontierAgent.Core;
using static FrontierAgent.Windows.Controls;

namespace FrontierAgent.Windows;

internal sealed class MainWindow : Window
{
    private Settings settings;
    private Conversation current = new();
    private readonly List<Store.Summary> sessions;
    private BridgeProcess? bridge;
    private string signature = "";
    private readonly BrowserHost browser = new();
    private readonly ListBox history = new() { BorderThickness = new Thickness(0), Background = Brushes.Transparent };
    private readonly StackPanel messages = new(), sidebar = new();
    private readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    private readonly TextBox draft = new() { AcceptsReturn = true, MinHeight = 70, MaxHeight = 180, TextWrapping = TextWrapping.Wrap, Padding = new Thickness(12), VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    private readonly ComboBox models = new() { MinWidth = 180, MaxWidth = 390, Padding = new Thickness(8) };
    private readonly ComboBox mode = new() { ItemsSource = new[] { "深度研究", "团队研究" }, Margin = new Thickness(8, 0, 8, 0), Padding = new Thickness(8) };
    private readonly TextBlock status = Label("准备开始研究");
    private readonly Button send, retry, stop;
    private readonly DispatcherTimer timer;
    private readonly DispatcherTimer draftTimer = new() { Interval = TimeSpan.FromMilliseconds(450) };
    private bool dirty, changing, closing, updatingMode, navigating, sending, stopRequested;
    private readonly Dictionary<string, ApprovalWindow> approvals = [];
    private readonly Dictionary<Entry, (string Text, FrameworkElement View)> entryViews = [];
    private TaskCompletionSource<bool>? ready;
    private string lastDiagnostic = "";
    public MainWindow()
    {
        settings = Store.LoadSettings(); sessions = Store.Conversations();
        Title = "FA · FrontierAgent"; Width = 1180; Height = 840; MinWidth = 820; MinHeight = 580;
        FontFamily = new FontFamily("Segoe UI, Microsoft YaHei UI"); Foreground = new SolidColorBrush(Color.FromRgb(35, 39, 37)); Background = new SolidColorBrush(Color.FromRgb(248, 247, 244));
        var layout = new DockPanel { Margin = new Thickness(20) }; Content = layout;
        sidebar.Width = 208; sidebar.Margin = new Thickness(0, 0, 20, 0); DockPanel.SetDock(sidebar, Dock.Left); layout.Children.Add(sidebar);
        sidebar.Children.Add(Label("FA", 32)); sidebar.Children.Add(Label("研究 · 推理 · 创作", 13));
        sidebar.Children.Add(Button("＋ 新研究", async () => await NewAsync()));
        sidebar.Children.Add(Button("设置", () => EditSettings()));
        sidebar.Children.Add(Button("安装与使用说明", () => System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, "WINDOWS-README.md")) { UseShellExecute = true })));
        sidebar.Children.Add(Label("最近研究", 12)); sidebar.Children.Add(history);
        history.SelectionChanged += async (_, _) => { if (!changing && history.SelectedItem is Store.Summary c && c.Id != current.Id) await SelectAsync(c); };
        var main = new DockPanel(); layout.Children.Add(main);
        var top = new WrapPanel { Margin = new Thickness(0, 0, 0, 12) }; DockPanel.SetDock(top, Dock.Top); main.Children.Add(top);
        top.Children.Add(models); models.SelectionChanged += (_, _) => { if (models.SelectedItem is ModelChoice c) { settings.GroupId = c.GroupId; settings.Model = c.Model; Store.SaveSettings(settings); } };
        mode.SelectionChanged += (_, _) =>
        {
            if (updatingMode || current.Running || current.SessionId.Length > 0) return;
            current.Mode = settings.Mode = mode.SelectedIndex == 1 ? "agent_team" : "react";
            Store.SaveSettings(settings);
        }; top.Children.Add(mode);
        var efforts = new[] { "low", "medium", "high", "xhigh" }; var effort = new ComboBox { ItemsSource = new[] { "低", "中", "高", "极高" }, SelectedIndex = Math.Max(0, Array.IndexOf(efforts, settings.Effort)), Padding = new Thickness(8) };
        effort.SelectionChanged += (_, _) => settings.Effort = efforts[effort.SelectedIndex]; top.Children.Add(effort);
        var bottom = new StackPanel(); DockPanel.SetDock(bottom, Dock.Bottom); main.Children.Add(bottom);
        bottom.Children.Add(status); bottom.Children.Add(draft);
        var actions = new WrapPanel { Margin = new Thickness(0, 10, 0, 0) }; bottom.Children.Add(actions);
        send = Button("开始研究", async () => await SendAsync(false)); actions.Children.Add(send);
        retry = Button("重试上一条", async () => await SendAsync(true)); actions.Children.Add(retry);
        stop = Button("停止", async () => await StopAsync()); actions.Children.Add(stop);
        actions.Children.Add(Button("导出 Markdown", () => Export())); actions.Children.Add(Button("打开 output", () => Reveal()));
        scroll.Content = messages; main.Children.Add(scroll);
        draft.PreviewKeyDown += async (_, e) => { if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.Control) { e.Handled = true; await SendAsync(false); } };
        timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) }; timer.Tick += (_, _) => { if (dirty) Render(); }; timer.Start();
        draft.TextChanged += (_, _) =>
        {
            if (current.Draft == draft.Text) return;
            current.Draft = draft.Text;
            draftTimer.Stop(); draftTimer.Start();
        };
        draftTimer.Tick += (_, _) => FlushDraft();
        Closing += OnClosing;
        RefreshModels(); RefreshHistory(); Render();
    }
    private void RefreshModels()
    {
        var choices = ModelChoice.From(settings); models.ItemsSource = choices;
        models.SelectedItem = choices.Find(c => c.GroupId == settings.GroupId && c.Model == settings.Model) ?? choices.FirstOrDefault();
    }
    private void RefreshHistory() { changing = true; history.ItemsSource = null; history.ItemsSource = sessions; history.SelectedItem = sessions.Find(x => x.Id == current.Id); changing = false; }
    private void Persist()
    {
        var summary = Store.Save(current);
        sessions.RemoveAll(x => x.Id == current.Id);
        sessions.Insert(0, summary);
        RefreshHistory();
    }
    private void FlushDraft()
    {
        if (!draftTimer.IsEnabled) return;
        draftTimer.Stop();
        if (current.Draft.Length > 0 || current.Entries.Count > 0 || sessions.Any(x => x.Id == current.Id)) Persist();
    }
    private void EditSettings()
    {
        var window = new SettingsWindow(settings) { Owner = this };
        if (window.ShowDialog() == true) { settings = window.Value; RefreshModels(); }
    }
    private async Task NewAsync()
    {
        if (navigating || closing || sending) return;
        if (current.Running) { MessageBox.Show(this, "请先停止当前研究。", "FA"); return; }
        navigating = true; Render();
        try { await DisconnectAsync(); FlushDraft(); current = new(); draft.Text = ""; }
        finally { navigating = false; RefreshHistory(); Render(); }
    }
    private async Task SelectAsync(Store.Summary c)
    {
        if (navigating || closing || sending) { RefreshHistory(); return; }
        if (current.Running) { RefreshHistory(); MessageBox.Show(this, "请先停止当前研究。", "FA"); return; }
        navigating = true; Render();
        try { await DisconnectAsync(); FlushDraft(); current = Store.Open(c.Id); draft.Text = current.Draft; }
        catch (Exception e) { MessageBox.Show(this, e.Message, "无法打开会话"); }
        finally { navigating = false; RefreshHistory(); Render(); }
    }
    private async Task DisconnectAsync()
    {
        var old = bridge; bridge = null; CloseApprovals(); browser.Dispose();
        if (old is not null) await old.DisposeAsync();
    }
    private async Task ConnectAsync()
    {
        var desired = JsonSerializer.Serialize(new { settings.GroupId, settings.Model, mode = current.ResearchMode(settings.Mode), settings.Effort, current.Workspace, settings.CodexExecutable, settings.PreferEgo, settings.BrowserExecutable, group = settings.SelectedGroup });
        if (bridge is { Alive: true } && signature == desired) return;
        await DisconnectAsync(); signature = desired;
        var client = new BridgeProcess(); bridge = client; browser.Executable = settings.BrowserExecutable; ready = new(); lastDiagnostic = "";
        client.Event += e => Dispatcher.BeginInvoke(() => Handle(client, e));
        client.Diagnostic += _ => Dispatcher.BeginInvoke(() => { if (bridge == client) lastDiagnostic = "研究引擎启动失败。请在设置中检查环境、模型协议和 Codex 登录。"; });
        client.Exited += code => Dispatcher.BeginInvoke(() =>
        {
            if (bridge != client) return;
            CloseApprovals();
            ready?.TrySetResult(false);
            if (current.Running) { current.MarkInterrupted(); Persist(); dirty = true; }
        });
        await client.StartAsync(settings, current);
        if (!await ready.Task.WaitAsync(TimeSpan.FromSeconds(45))) throw new IOException(lastDiagnostic.Length > 0 ? lastDiagnostic : "研究引擎没有就绪，请检查设置。");
    }
    private async Task SendAsync(bool isRetry)
    {
        if (current.Running || navigating || closing || sending) return;
        var text = isRetry ? current.LastRequest : draft.Text.Trim(); if (text.Length == 0) return;
        sending = true; stopRequested = false;
        try
        {
            _ = settings.EnvironmentOverlay();
            if (current.Workspace.Length == 0) current.Workspace = settings.Workspace;
            if (!isRetry) { current.Begin(text); draft.Clear(); } else { current.Failed = false; current.Running = true; current.Progress = "使用当前模型重试…"; }
            draftTimer.Stop(); Persist(); Render(); await ConnectAsync();
            if (stopRequested)
            {
                current.Running = false; current.Progress = "已停止，可继续研究";
                Persist(); return;
            }
            await bridge!.SendAsync(new { t = "task", text });
            // A click during the pipe write must land after the task command.
            if (stopRequested) await bridge.SendAsync(new { t = "stop" });
            Persist();
        }
        catch (Exception e)
        {
            await DisconnectAsync();
            current.Running = false; current.Failed = true;
            current.Entries.Add(new() { Role = "error", Text = e.Message }); current.Progress = "任务未完成，可切换模型重试";
            Persist(); Render();
        }
        finally { sending = false; Render(); }
    }
    private async Task StopAsync()
    {
        if (!current.Running) return;
        stopRequested = true; CloseApprovals();
        current.Progress = "正在停止，请等待本轮工具完成…"; dirty = true;
        // SendAsync owns ordering until startup and the task write finish.
        if (sending) return;
        var client = bridge;
        if (client is null) return;
        try { await client.SendAsync(new { t = "stop" }); }
        catch (IOException) { /* The exit callback reports a disconnected engine. */ }
    }
    private void CloseApprovals(string? id = null)
    {
        foreach (var key in approvals.Keys.Where(key => id is null || key == id).ToArray())
        {
            var prompt = approvals[key]; approvals.Remove(key); prompt.Invalidate();
        }
    }
    private async void Handle(BridgeProcess source, JsonElement e)
    {
        if (source != bridge) return;
        var type = e.Text("t");
        if (type == "browser_request")
        {
            int.TryParse(e.Text("timeout_s"), out var timeout);
            var output = await browser.InvokeAsync(e.Text("id"), e.Text("action"), e.Text("script"), timeout);
            if (source == bridge && source.Alive)
            {
                try { await source.SendAsync(new { t = "browser_response", id = e.Text("id"), output }); }
                catch (IOException)
                {
                    // In particular, a huge browser result must resolve the
                    // pending tool instead of escaping this async UI callback.
                    if (source == bridge && source.Alive)
                    {
                        try { await source.SendAsync(new { t = "browser_response", id = e.Text("id"), output = "ego-browser response could not be delivered; request a smaller result." }); }
                        catch (IOException) { }
                    }
                }
            }
            return;
        }
        if (type == "browser_cancel") { browser.Cancel(e.Text("id")); return; }
        if (type == "approval_cancel") { CloseApprovals(e.Text("id")); return; }
        if (type == "approval_request")
        {
            var id = e.Text("id");
            if (stopRequested)
            {
                // A tool may request approval after the stop command was read
                // but before the engine reaches its next turn boundary.
                try { await source.SendAsync(new { t = "approval_response", id, approved = false, feedback = "[stopped]" }); }
                catch (IOException) { }
                return;
            }
            if (approvals.ContainsKey(id)) return;
            var prompt = new ApprovalWindow(e) { Owner = this };
            approvals.Add(id, prompt); prompt.Show();
            var answer = await prompt.Completion;
            var stillPending = approvals.TryGetValue(id, out var pending) && pending == prompt;
            if (stillPending) approvals.Remove(id);
            if (stillPending && answer is not null && source == bridge && source.Alive && !stopRequested)
            {
                try { await source.SendAsync(new { t = "approval_response", id, approved = answer.Approved, feedback = answer.Feedback }); }
                catch (IOException) { }
            }
            return;
        }
        if (type is "task_end" or "stopping" or "exit") CloseApprovals();
        current.Apply(e); if (type == "hello") ready?.TrySetResult(true); if (type == "error" && ready?.Task.IsCompleted == false) { lastDiagnostic = e.Text("msg"); ready.TrySetResult(false); }
        dirty = true; if (type is "hello" or "tool_call" or "tool_result" or "task_end" or "final" or "error") Persist();
    }
    private void Render()
    {
        dirty = false; bool atEnd = scroll.VerticalOffset >= scroll.ScrollableHeight - 40;
        messages.Children.Clear();
        if (current.Entries.Count == 0) { messages.Children.Add(Label("从一个值得研究的问题开始", 28)); messages.Children.Add(Label("FA 会拆解问题、检索来源、调用工具并整理报告。\n首次使用请在设置中检查内置研究环境并添加模型。")); }
        foreach (var entry in current.Entries)
        {
            if (entry.Text.Length == 0) continue;
            if (entryViews.TryGetValue(entry, out var cached) && cached.Text == entry.Text) { messages.Children.Add(cached.View); continue; }
            if (entry.Role is "tool" or "thinking" or "plan" or "note")
            {
                // Keep tool output inspectable without rebuilding thousands of controls.
                var expand = new Expander { Header = entry.Role == "thinking" ? "推理过程" : entry.Text.Split('\n')[0], Margin = new Thickness(0, 4, 0, 8) };
                expand.Expanded += (_, _) => { if (expand.Content == null) expand.Content = new TextBox { Text = entry.Text, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 360, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }; }; entryViews[entry] = (entry.Text, expand); messages.Children.Add(expand); continue;
            }
            var panel = new StackPanel { Margin = new Thickness(14) };
            var heading = new DockPanel(); heading.Children.Add(Label(entry.Role == "user" ? "我" : entry.Role == "report" ? "研究报告" : entry.Role == "error" ? "需要处理" : "FA", 12));
            var copy = Button("复制", () => Controls.Copy(entry.Text)); copy.HorizontalAlignment = HorizontalAlignment.Right; heading.Children.Add(copy); panel.Children.Add(heading);
            panel.Children.Add(Markdown.View(entry.Text));
            var bubble = new Border { Child = panel, CornerRadius = new CornerRadius(12), Background = entry.Role == "user" ? new SolidColorBrush(Color.FromRgb(241, 235, 225)) : Brushes.White, BorderThickness = new Thickness(entry.Role == "error" ? 1 : 0), BorderBrush = Brushes.IndianRed, Margin = new Thickness(0, 5, 0, 12) };
            entryViews[entry] = (entry.Text, bubble); messages.Children.Add(bubble);
        }
        foreach (var stale in entryViews.Keys.Where(e => !current.Entries.Contains(e)).ToArray()) entryViews.Remove(stale);
        status.Text = current.Progress; retry.Visibility = current.Failed && current.LastRequest.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        send.IsEnabled = !current.Running && !navigating && !sending; retry.IsEnabled = send.IsEnabled; stop.IsEnabled = current.Running && !stopRequested;
        history.IsEnabled = !navigating && !sending; draft.IsEnabled = !navigating;
        updatingMode = true;
        mode.SelectedIndex = current.ResearchMode(settings.Mode) == "agent_team" ? 1 : 0;
        updatingMode = false;
        mode.IsEnabled = !current.Running && !navigating && !sending && current.SessionId.Length == 0;
        mode.ToolTip = current.SessionId.Length > 0 ? "当前会话保留原研究模式；切换模式请新建研究。" : "选择本次研究的模式";
        if (atEnd) scroll.ScrollToEnd();
    }
    private void Export()
    {
        var dialog = new SaveFileDialog { FileName = "FA-report.md", Filter = "Markdown|*.md" };
        if (dialog.ShowDialog(this) == true) File.WriteAllText(dialog.FileName, current.Report.Length > 0 ? current.Report : current.Markdown(), new System.Text.UTF8Encoding(false));
    }
    private void Reveal()
    {
        var path = current.Outputs;
        // Keep old WSL reports reachable, but every new session uses local paths.
        if (current.Distribution.Length > 0 && path.StartsWith('/') && current.Distribution.IndexOfAny(['\\', '/']) < 0)
            path = "\\\\wsl.localhost\\" + current.Distribution + path.Replace('/', '\\');
        if (!Path.IsPathFullyQualified(path) || !Directory.Exists(path)) { MessageBox.Show(this, "当前会话的 output 目录不存在。"); return; }
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe") { ArgumentList = { path } });
    }
    private async void OnClosing(object? sender, CancelEventArgs e)
    {
        if (closing) return;
        if (navigating || sending) { e.Cancel = true; return; }
        if (current.Running)
        {
            e.Cancel = true; WindowState = WindowState.Minimized;
            status.Text = "研究继续在后台运行；停止任务后可关闭应用。"; return;
        }
        e.Cancel = true; closing = true; timer.Stop(); FlushDraft(); Store.SaveSettings(settings);
        await DisconnectAsync(); Dispatcher.BeginInvoke(new Action(Close));
    }
}
