using System.Text.Json;

namespace FrontierAgent.Core;

public sealed class Entry
{
    public string Role { get; set; } = "assistant";
    public string Text { get; set; } = "";
    public string AttemptId { get; set; } = "";
}

public sealed class Conversation
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string SessionId { get; set; } = "";
    public string Mode { get; set; } = "";
    public string Title { get; set; } = "新研究";
    public string Workspace { get; set; } = "";
    public string Distribution { get; set; } = "";
    public string Outputs { get; set; } = "";
    public string LastRequest { get; set; } = "";
    public bool Failed { get; set; }
    public List<Entry> Entries { get; set; } = [];
    public string Report { get; set; } = "";
    public string Draft { get; set; } = "";
    public bool Running { get; set; }
    [System.Text.Json.Serialization.JsonIgnore] public string Progress { get; set; } = "就绪";
    public override string ToString() => Title;

    public string ResearchMode(string fallback)
    {
        if (Mode is "react" or "agent_team") return Mode;
        // Pre-review chat files did not store Mode. Standard engine session IDs
        // include it; the next hello remains authoritative for resumed state.
        var match = System.Text.RegularExpressions.Regex.Match(SessionId, @"-(react|agent_team)-[a-f0-9]{4}$");
        return match.Success ? match.Groups[1].Value : fallback;
    }

    public void MarkInterrupted()
    {
        Running = false;
        Failed = true;
        Progress = "任务已中断，请先检查工具记录和输出文件";
        Add("error", Progress + "。重试上一条可能再次执行已开始的工具。");
    }

    public void Begin(string request)
    {
        LastRequest = request;
        if (Entries.Count == 0) Title = request.Length > 36 ? request[..36] + "…" : request;
        Entries.Add(new() { Role = "user", Text = request });
        Failed = false;
        Running = true;
        Progress = "启动研究引擎…";
    }

    public void Apply(JsonElement e)
    {
        var kind = e.Text("t");
        switch (kind)
        {
            case "hello":
                SessionId = e.Text("session_id");
                if (e.Text("mode") is "react" or "agent_team") Mode = e.Text("mode");
                Outputs = e.Text("host_outputs_dir");
                if (Outputs.Length == 0) Outputs = e.Text("outputs_dir");
                Progress = "研究引擎已连接";
                break;
            case "task_begin": Running = true; Progress = "正在研究…"; break;
            case "task_end":
                Running = false;
                Progress = Failed ? "任务失败，可切换模型后重试" : e.Flag("stopped") || e.Flag("cancelled") ? "已停止，可继续研究" : "本轮完成";
                break;
            case "delta":
                var role = e.Text("channel") == "thinking" ? "thinking" : "assistant";
                var attempt = e.Text("attempt_id");
                var entry = Entries.LastOrDefault(x => x.AttemptId == attempt && x.Role == role);
                if (entry == null || attempt.Length == 0)
                {
                    entry = new() { Role = role, AttemptId = attempt };
                    Entries.Add(entry);
                }
                entry.Text += e.Text("text");
                break;
            case "attempt" when e.Flag("discard"):
                Entries.RemoveAll(x => x.AttemptId.Length > 0 && x.AttemptId == e.Text("attempt_id"));
                break;
            case "turn": Progress = $"研究第 {e.Text("turn")} 轮 · 本轮 {e.Text("tool_calls")} 次工具调用"; break;
            case "turn_text":
                Add("thinking", e.Text("thinking")); Add("assistant", e.Text("ai_text")); break;
            case "tool_call":
                Add("tool", $"调用 {e.Text("name")}\n{e.Text("args")}"); break;
            case "tool_result":
                Add("tool", $"{e.Text("name")} · {(e.Flag("is_error") ? "失败" : "结果")}\n{e.Text("result")}"); break;
            case "todos": Add("plan", e.Text("items")); break;
            case "final":
                Report = e.Text("text"); Add("report", Report); break;
            case "incomplete":
                Add("assistant", e.Text("text")); Failed = true; break;
            case "error": case "llm_failure":
                Failed = true; Add("error", e.Text("msg")); break;
            case "note": case "queued":
                Add("note", e.Text(kind == "note" ? "msg" : "text")); break;
            case "stopping": Progress = "正在保存研究进度并停止…"; break;
        }
    }

    private void Add(string role, string text)
    {
        if (!string.IsNullOrWhiteSpace(text) && text != "null") Entries.Add(new() { Role = role, Text = text });
    }
    public string Markdown() => string.Join("\n\n---\n\n", Entries.Where(x => x.Role is "user" or "assistant" or "report" or "error")
        .Select(x => $"### {(x.Role == "user" ? "我" : x.Role == "report" ? "研究报告" : "FA")}\n\n{x.Text}"));
}

public static class JsonFields
{
    public static string Text(this JsonElement e, string key) => e.TryGetProperty(key, out var v)
        && v.ValueKind != JsonValueKind.Null ? v.ValueKind == JsonValueKind.String ? v.GetString() ?? "" : v.ToString() : "";
    public static bool Flag(this JsonElement e, string key) => e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.True;
}
