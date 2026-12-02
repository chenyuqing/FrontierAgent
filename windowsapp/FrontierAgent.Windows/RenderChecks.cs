using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Text.Json;
using System.Runtime.InteropServices;
using System.Windows.Interop;
using System.Windows.Threading;

namespace FrontierAgent.Windows;
internal static class RenderChecks
{
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindowEnabled(IntPtr window);
    internal const string Sample = "# 研究结果 · 数学与表格\n\n行内公式 $E=mc^2$ 与 \\(\\alpha+\\beta\\) 保持文字基线。\n\n$$\n\\frac{-b+\\sqrt{b^2-4ac}}{2a}\n$$\n\n| 项目 | 数值 | 说明 |\n| :--- | ---: | :---: |\n| 分式 | $\\frac{1}{2}$ | 同列对齐 |\n| `x|y` | 12.5 | 转义 A\\|B |\n| 缺列 |\n\n```python\nvalue = '$literal$'\nprint(value)\n```\n\n- 支持 **重点**、*斜体*和[来源](https://example.com)\n\\[\\sum_{i=1}^{n}i=\\frac{n(n+1)}{2}\\]";
    public static int Run(string output)
    {
        Directory.CreateDirectory(output);
        foreach (var width in new[] { 420, 760, 1100 })
        {
            var content = new Border { Background = Brushes.White, Padding = new Thickness(20), Child = Markdown.View(Sample) };
            content.Measure(new Size(width, double.PositiveInfinity)); content.Arrange(new Rect(0, 0, width, content.DesiredSize.Height)); content.UpdateLayout();
            if (content.ActualHeight <= 200 || content.ActualHeight > 5000) throw new InvalidOperationException("Invalid content height");
            var bitmap = new RenderTargetBitmap(width, (int)Math.Ceiling(content.ActualHeight), 96, 96, PixelFormats.Pbgra32); bitmap.Render(content);
            var encoder = new PngBitmapEncoder(); encoder.Frames.Add(BitmapFrame.Create(bitmap)); using var file = File.Create(Path.Combine(output, $"rich-text-{width}.png")); encoder.Save(file);
        }
        if (Markdown.Formula(@"\frac{1}{2}", true) is not Image) throw new InvalidOperationException("Native math rendering failed");
        var settings = new Core.Settings { Groups = [new() { Name = "fixture", ApiKey = "fixture-secret", Models = ["test"] }] };
        // DPAPI round-trip, with preservation of any pre-existing user settings.
        var prior = File.Exists(Store.SettingsPath) ? File.ReadAllBytes(Store.SettingsPath) : null;
        try
        {
            Store.SaveSettings(settings);
            if (System.Text.Encoding.UTF8.GetString(File.ReadAllBytes(Store.SettingsPath)).Contains("fixture-secret")) throw new InvalidOperationException("Plaintext key");
            if (Store.LoadSettings().Groups[0].ApiKey != "fixture-secret") throw new InvalidOperationException("DPAPI roundtrip");
        }
        finally { if (prior is null) File.Delete(Store.SettingsPath); else File.WriteAllBytes(Store.SettingsPath, prior); }
        CheckApprovalWindows();
        CheckStartupStop(output);
        File.WriteAllText(Path.Combine(output, "result.txt"), "PASS: 3 native WPF layouts, formula rendering, DPAPI secret roundtrip, modeless approval/consent/cancellation, stop before engine ready\n");
        return 0;
    }

    private static void CheckApprovalWindows()
    {
        var previous = Application.Current.ShutdownMode;
        Application.Current.ShutdownMode = ShutdownMode.OnExplicitShutdown;
        var owner = new Window { Title = "FA approval check", Width = 300, Height = 200 };
        try
        {
            owner.Show();
            using var request = JsonDocument.Parse("""{"name":"bash","target":"fixture","dangerous":"confirmation required"}""");
            var approval = new ApprovalWindow(request.RootElement) { Owner = owner }; approval.Show();
            if (!IsWindowEnabled(new WindowInteropHelper(owner).Handle)) throw new Exception("Approval blocked the main Stop button.");
            var panel = (StackPanel)((ScrollViewer)approval.Content).Content;
            var allow = panel.Children.OfType<Button>().First();
            allow.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            if (approval.Completion.IsCompleted) throw new Exception("Dangerous tool approved without yes.");
            panel.Children.OfType<TextBox>().Single(x => !x.IsReadOnly).Text = "yes";
            allow.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            if (!approval.Completion.IsCompleted || approval.Completion.Result?.Approved != true) throw new Exception("Explicit approval was lost.");
            var expired = new ApprovalWindow(request.RootElement) { Owner = owner }; expired.Show(); expired.Invalidate();
            if (!expired.Completion.IsCompleted || expired.Completion.Result is not null || expired.IsVisible) throw new Exception("Cancelled prompt remained active.");
            var rejected = new ApprovalWindow(request.RootElement) { Owner = owner }; rejected.Show(); rejected.Close();
            if (!rejected.Completion.IsCompleted || rejected.Completion.Result?.Approved != false) throw new Exception("Dismissal must reject a tool.");
        }
        finally { owner.Close(); Application.Current.ShutdownMode = previous; }
    }

    private static IEnumerable<T> Children<T>(DependencyObject root) where T : DependencyObject
    {
        foreach (var child in LogicalTreeHelper.GetChildren(root).OfType<DependencyObject>())
        {
            if (child is T match) yield return match;
            foreach (var descendant in Children<T>(child)) yield return descendant;
        }
    }

    private static void PumpUntil(Func<bool> completed)
    {
        var deadline = DateTime.UtcNow.AddSeconds(60);
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(25) };
        timer.Tick += (_, _) => { if (completed() || DateTime.UtcNow >= deadline) frame.Continue = false; };
        timer.Start();
        try { Dispatcher.PushFrame(frame); }
        finally { timer.Stop(); }
        if (!completed()) throw new Exception("Window interaction timed out.");
    }

    private static void CheckStartupStop(string output)
    {
        var previousRoot = Store.Root;
        var previousShutdown = Application.Current.ShutdownMode;
        var previousContext = SynchronizationContext.Current;
        // This check drives the dispatcher directly instead of Application.Run.
        // Install the same context before async button handlers capture it.
        SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(Dispatcher.CurrentDispatcher));
        Application.Current.ShutdownMode = ShutdownMode.OnExplicitShutdown;
        MainWindow? window = null;
        try
        {
            // Exercise the real window and bundled bridge in an isolated store.
            Store.Root = Path.Combine(Path.GetFullPath(output), "interaction-" + Guid.NewGuid());
            Store.SaveSettings(new Core.Settings
            {
                Workspace = Path.Combine(Store.Root, "workspace"), GroupId = "fixture", Model = "fixture",
                Groups = [new() { Id = "fixture", Models = ["fixture"], BaseUrl = "http://127.0.0.1:1/v1", ApiKey = "fixture" }]
            });
            window = new MainWindow(); window.Show();
            var start = Children<Button>(window).Single(x => Equals(x.Content, "开始研究"));
            var stop = Children<Button>(window).Single(x => Equals(x.Content, "停止"));
            var draft = Children<TextBox>(window).Single(x => x.AcceptsReturn && !x.IsReadOnly);
            draft.Text = "Stop this request before the engine sends it to the model.";
            // Both clicks precede processing hello on the UI dispatcher.
            start.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            if (!stop.IsEnabled) throw new Exception("Stop is unavailable during startup.");
            stop.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            PumpUntil(() => start.IsEnabled);
            if (!Children<TextBlock>(window).Any(x => x.Text == "已停止，可继续研究")) throw new Exception("Startup stop was lost.");
            var chat = Store.Open(Store.Conversations().Single().Id);
            if (chat.Failed || chat.Entries.Count != 1 || chat.Entries[0].Role != "user" || chat.SessionId.Length == 0)
                throw new Exception("Startup cancellation sent a task or lost its resumable session.");
            draft.Text = "切换研究前保留的草稿";
            Children<Button>(window).Single(x => Equals(x.Content, "＋ 新研究")).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            PumpUntil(() => draft.Text.Length == 0);
            var list = Children<ListBox>(window).Single();
            list.SelectedIndex = 0;
            PumpUntil(() => draft.Text == "切换研究前保留的草稿");
            chat = Store.Open(chat.Id);
            chat.Running = true; Store.Save(chat);
            var recovered = Store.Open(chat.Id);
            if (recovered.Running || !recovered.Failed || recovered.SessionId != chat.SessionId ||
                Store.Open(chat.Id).Entries.Count != recovered.Entries.Count)
                throw new Exception("Interrupted research was replayed or recovery was not persisted.");
            window.Close(); PumpUntil(() => !window.IsVisible);
            window = null;
        }
        finally
        {
            if (window is { IsVisible: true }) window.Close();
            Store.Root = previousRoot;
            Application.Current.ShutdownMode = previousShutdown;
            SynchronizationContext.SetSynchronizationContext(previousContext);
        }
    }
}
