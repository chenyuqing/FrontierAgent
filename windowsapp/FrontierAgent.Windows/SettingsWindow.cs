using System.Net.Http;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using FrontierAgent.Core;
using static FrontierAgent.Windows.Controls;

namespace FrontierAgent.Windows;

internal sealed class SettingsWindow : Window
{
    public Settings Value { get; }
    public SettingsWindow(Settings source)
    {
        Value = JsonSerializer.Deserialize<Settings>(JsonSerializer.Serialize(source))!;
        Title = "FA · 设置"; Width = 780; Height = 780; MinWidth = 600; MinHeight = 500;
        var outer = new DockPanel { Margin = new Thickness(24) }; Content = outer;
        var save = Button("保存设置", () => { Store.SaveSettings(Value); DialogResult = true; });
        DockPanel.SetDock(save, Dock.Bottom); outer.Children.Add(save);
        var tabs = new TabControl(); outer.Children.Add(tabs);
        var runtime = new StackPanel { Margin = new Thickness(16) };
        tabs.Items.Add(new TabItem { Header = "运行环境", Content = new ScrollViewer { Content = runtime, VerticalScrollBarVisibility = ScrollBarVisibility.Auto } });
        runtime.Children.Add(Label("FA 研究引擎与 Codex CLI 已内置，可直接在 Windows 运行。", 17));
        var work = Field(runtime, "研究文件夹", Value.Workspace); work.TextChanged += (_, _) => Value.Workspace = work.Text;
        runtime.Children.Add(Button("选择研究文件夹", () =>
        {
            var dialog = new Microsoft.Win32.OpenFolderDialog { Title = "选择研究文件夹" };
            if (dialog.ShowDialog(this) == true) work.Text = dialog.FolderName;
        }));
        var codex = Field(runtime, "自定义 codex.exe 路径（留空使用内置版本）", Value.CodexExecutable); codex.TextChanged += (_, _) => Value.CodexExecutable = codex.Text;
        var status = Label("");
        runtime.Children.Add(Button("检查研究环境", async () =>
        {
            status.Text = "检查中…";
            await using var bridge = new BridgeProcess(); var success = new TaskCompletionSource<bool>();
            bridge.Event += e => { if (e.Text("t") == "probe") success.TrySetResult(e.Flag("ok")); else if (e.Text("t") == "error") Dispatcher.Invoke(() => status.Text = e.Text("msg")); };
            bridge.Exited += _ => success.TrySetResult(false);
            try
            {
                await bridge.StartAsync(Value, new(), true);
                if (await success.Task.WaitAsync(TimeSpan.FromSeconds(35))) status.Text = "内置 FA、Python、Bash 和 Codex CLI 已就绪。";
                else if (status.Text == "检查中…") status.Text = "检测失败：内置运行时可能不完整，请重新安装完整安装包。";
            }
            catch (Exception e) { status.Text = e.Message; }
        }));
        runtime.Children.Add(status);
        runtime.Children.Add(Button("登录 Codex", () =>
        {
            try { BundledRuntime.Login(Value.CodexExecutable); status.Text = "请在打开的 Codex 窗口中按提示登录，完成后检查登录状态。"; }
            catch (Exception e) { status.Text = e.Message; }
        }));
        runtime.Children.Add(Button("检查 Codex 登录状态", async () =>
        {
            try { status.Text = await BundledRuntime.LoginStatusAsync(Value.CodexExecutable); }
            catch (Exception e) { status.Text = e.Message; }
        }));
        runtime.Children.Add(Label("使用 codex_cli 时先登录 Codex，再在模型组中填写模型 ID。登录保存在当前 Windows 用户的 Codex 配置中。设置保存后在下一次任务生效。"));
        var browser = new StackPanel { Margin = new Thickness(16) };
        tabs.Items.Add(new TabItem { Header = "浏览器", Content = browser });
        var prefer = new CheckBox { Content = "联网研究优先使用 ego-browser", IsChecked = Value.PreferEgo, Margin = new Thickness(0, 8, 0, 14) };
        prefer.Checked += (_, _) => Value.PreferEgo = true; prefer.Unchecked += (_, _) => Value.PreferEgo = false; browser.Children.Add(prefer);
        var path = Field(browser, "Windows ego-browser 完整路径（留空使用 PATH）", Value.BrowserExecutable);
        path.TextChanged += (_, _) => Value.BrowserExecutable = path.Text;
        var bstatus = Label("");
        browser.Children.Add(Button("检查浏览器安装", async () =>
        {
            bstatus.Text = "检查中…"; using var host = new BrowserHost { Executable = path.Text };
            var guide = await host.InvokeAsync(Guid.NewGuid().ToString(), "skill", "", 10);
            bstatus.Text = guide.Contains("[ego-browser:skill] end of guide") && !guide.StartsWith("ego-browser failed") ? "ego-browser 已就绪，当前版本指南可读取。" : guide;
        }));
        browser.Children.Add(bstatus);
        browser.Children.Add(Label("研究时由 Windows 上的 ego lite 打开网页。登录、验证码或用户接管需要你在浏览器中处理。"));
        var models = new DockPanel { Margin = new Thickness(16) }; tabs.Items.Add(new TabItem { Header = "模型组", Content = models });
        var list = new ListBox { Width = 155, DisplayMemberPath = "Name", Margin = new Thickness(0, 0, 18, 0) };
        var side = new StackPanel { Width = 175 }; DockPanel.SetDock(side, Dock.Left); models.Children.Add(side); side.Children.Add(list);
        var detail = new StackPanel(); models.Children.Add(new ScrollViewer { Content = detail, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        void Refresh() { var selected = list.SelectedItem; list.ItemsSource = null; list.ItemsSource = Value.Groups; list.SelectedItem = selected ?? Value.Groups.FirstOrDefault(); }
        side.Children.Add(Button("添加模型组", () => { var g = new ModelGroup(); Value.Groups.Add(g); Refresh(); list.SelectedItem = g; }));
        side.Children.Add(Button("删除选中组", () => { if (list.SelectedItem is ModelGroup g) { Value.Groups.Remove(g); Refresh(); } }));
        list.SelectionChanged += (_, _) =>
        {
            detail.Children.Clear(); if (list.SelectedItem is not ModelGroup g) return;
            var name = Field(detail, "名称", g.Name); name.TextChanged += (_, _) => { g.Name = name.Text; list.Items.Refresh(); };
            var endpoint = Field(detail, "Base URL", g.BaseUrl); endpoint.TextChanged += (_, _) => g.BaseUrl = endpoint.Text.Trim();
            var proto = Picker(detail, "调用协议", ["chat_completions", "responses", "anthropic", "codex_cli"], g.Protocol); proto.SelectionChanged += (_, _) => g.Protocol = (string)proto.SelectedItem;
            detail.Children.Add(Label("API Key（Windows 账户加密存储）"));
            var key = new PasswordBox { Password = g.ApiKey, Padding = new Thickness(8) }; key.PasswordChanged += (_, _) => g.ApiKey = key.Password; detail.Children.Add(key);
            var selectedModels = Field(detail, "首页可选模型（每行一个，可手动填写）", string.Join('\n', g.Models), true);
            selectedModels.TextChanged += (_, _) => g.Models = selectedModels.Text.Split(['\n', '\r'], StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).Distinct().ToList();
            var found = new StackPanel(); var feedback = Label("");
            detail.Children.Add(Button("手动获取模型列表", async () =>
            {
                try
                {
                    if (g.Protocol == "codex_cli") throw new InvalidOperationException("Codex 模型由提供方决定，请手动填写模型 ID。");
                    if (!Uri.TryCreate(g.BaseUrl.TrimEnd('/') + "/models", UriKind.Absolute, out var uri) || uri.Scheme is not ("https" or "http") || uri.UserInfo.Length > 0) throw new InvalidOperationException("端点无效。");
                    feedback.Text = "正在获取…";
                    using var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(20) };
                    using var request = new HttpRequestMessage(HttpMethod.Get, uri);
                    if (g.Protocol == "anthropic") { request.Headers.Add("x-api-key", g.ApiKey); request.Headers.Add("anthropic-version", "2023-06-01"); }
                    else if (g.ApiKey.Length > 0) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", g.ApiKey);
                    using var response = await client.SendAsync(request); response.EnsureSuccessStatusCode();
                    using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
                    found.Children.Clear();
                    foreach (var id in json.RootElement.GetProperty("data").EnumerateArray().Select(x => x.Text("id")).Where(x => x.Length > 0).Distinct().Order())
                    {
                        var check = new CheckBox { Content = id, IsChecked = g.Models.Contains(id), Margin = new Thickness(0, 4, 0, 4) };
                        check.Checked += (_, _) => { if (!g.Models.Contains(id)) g.Models.Add(id); selectedModels.Text = string.Join('\n', g.Models); };
                        check.Unchecked += (_, _) => { g.Models.Remove(id); selectedModels.Text = string.Join('\n', g.Models); }; found.Children.Add(check);
                    }
                    feedback.Text = "勾选后加入首页；不会自动获取。";
                }
                catch (Exception e) { feedback.Text = "获取失败：" + e.Message; }
            }));
            detail.Children.Add(feedback); detail.Children.Add(found);
        };
        Refresh();
    }
}
