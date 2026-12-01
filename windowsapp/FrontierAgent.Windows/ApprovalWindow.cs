using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using FrontierAgent.Core;
using static FrontierAgent.Windows.Controls;

namespace FrontierAgent.Windows;

internal sealed record ApprovalAnswer(bool Approved, string Feedback);

// Modeless so the main Stop button remains available while a tool awaits consent.
internal sealed class ApprovalWindow : Window
{
    private readonly TaskCompletionSource<ApprovalAnswer?> completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private ApprovalAnswer? answer;
    private bool invalidated;
    public Task<ApprovalAnswer?> Completion => completion.Task;

    public ApprovalWindow(JsonElement request)
    {
        Title = "FA · 工具执行确认"; Width = 660; Height = 540;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        var panel = new StackPanel { Margin = new Thickness(20) };
        Content = new ScrollViewer { Content = panel };
        panel.Children.Add(Label(request.Text("name"), 22));
        panel.Children.Add(new TextBox
        {
            Text = request.Text("target") + "\n\n" + request.Text("reason") + "\n\n" + request.Text("preview"),
            IsReadOnly = true, TextWrapping = TextWrapping.Wrap, AcceptsReturn = true,
            MaxHeight = 300, VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        });
        var dangerous = request.Text("dangerous").Length > 0;
        var feedback = Field(panel, dangerous ? "此操作有风险，输入 yes 后才能允许" : "可选反馈", "");
        panel.Children.Add(Button("允许本次", () =>
        {
            if (dangerous && feedback.Text != "yes") return;
            answer = new(true, ""); Close();
        }));
        panel.Children.Add(Button("拒绝", () => Close()));
        panel.Children.Add(Label("可回到主窗口点击“停止”来停止当前研究。"));
        Closed += (_, _) => completion.TrySetResult(invalidated ? null : answer ?? new(false, feedback.Text));
    }

    public void Invalidate()
    {
        if (completion.Task.IsCompleted) return;
        invalidated = true;
        Close();
    }
}
