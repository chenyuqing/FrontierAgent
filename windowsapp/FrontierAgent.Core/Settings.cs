using System.Text.Json.Serialization;

namespace FrontierAgent.Core;

public sealed class ModelGroup
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string Name { get; set; } = "新模型组";
    public string BaseUrl { get; set; } = "";
    public string ApiKey { get; set; } = "";
    public string Protocol { get; set; } = "chat_completions";
    public List<string> Models { get; set; } = [];
    public override string ToString() => Name;
}

public sealed class Settings
{
    public static string DefaultWorkspace => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "FA-Workspace");
    public string Workspace { get; set; } = DefaultWorkspace;
    public string BrowserExecutable { get; set; } = "";
    public bool PreferEgo { get; set; } = true;
    public string CodexExecutable { get; set; } = "";
    public string Effort { get; set; } = "high";
    public string Mode { get; set; } = "react";
    public string GroupId { get; set; } = "";
    public string Model { get; set; } = "";
    public List<ModelGroup> Groups { get; set; } = [];
    [JsonIgnore] public ModelGroup? SelectedGroup => Groups.Find(g => g.Id == GroupId);

    public void MigrateLegacyPaths()
    {
        if (!Path.IsPathFullyQualified(Workspace) || Workspace.StartsWith('/')) Workspace = DefaultWorkspace;
        if (CodexExecutable.StartsWith('/') || CodexExecutable.StartsWith('~')) CodexExecutable = "";
    }

    public Dictionary<string, string> EnvironmentOverlay()
    {
        var group = SelectedGroup ?? throw new InvalidOperationException("请先添加并选择模型组。");
        if (string.IsNullOrWhiteSpace(Model) || !group.Models.Contains(Model))
            throw new InvalidOperationException("请选择设置中已选定的模型。");
        if (group.Protocol != "codex_cli" &&
            (!Uri.TryCreate(group.BaseUrl, UriKind.Absolute, out var uri) ||
             uri.Scheme is not ("http" or "https") || !string.IsNullOrEmpty(uri.UserInfo)))
            throw new InvalidOperationException("请输入有效的 HTTP(S) 模型端点。");
        var env = new Dictionary<string, string>
        {
            ["OPENAI_PROVIDER"] = "openai", ["OPENAI_MODEL"] = Model,
            ["OPENAI_MODELS"] = Model, ["OPENAI_BASE_URL"] = group.BaseUrl,
            ["OPENAI_API_KEY"] = group.ApiKey, ["OPENAI_PROTOCOL"] = group.Protocol,
            ["OPENAI_REASONING_EFFORT"] = Effort,
            ["FRONTIER_AGENT_BROWSER"] = PreferEgo ? "ego" : "builtin",
            ["FRONTIER_AGENT_BROWSER_TRANSPORT"] = "desktop_pipe",
            ["MAIN_MAX_TURNS"] = "100", ["OPENAI_MAX_TOKENS"] = "16384",
            ["OPENAI_CONTEXT_WINDOW"] = "131072"
        };
        if (!string.IsNullOrWhiteSpace(CodexExecutable)) env["FRONTIER_AGENT_CODEX_BIN"] = CodexExecutable;
        return env;
    }
}

public sealed record ModelChoice(string GroupId, string Model, string Label)
{
    public override string ToString() => Label;
    public static List<ModelChoice> From(Settings settings) => settings.Groups.SelectMany(
        g => g.Models.Where(m => !string.IsNullOrWhiteSpace(m)).Distinct()
            .Select(m => new ModelChoice(g.Id, m, $"{g.Name} · {m}"))).ToList();
}
