using FrontierAgent.Core;
using System.Diagnostics;
using System.Text.Json;

int count = 0;
void Check(bool condition, string message) { if (!condition) throw new Exception(message); count++; }
JsonElement Event(string s) => JsonDocument.Parse(s).RootElement.Clone();
var settings = new Settings { Groups = [new() { Id = "a", Name = "A", BaseUrl = "https://example.com/v1", ApiKey = "fixture-key", Models = ["one", "two"] }], GroupId = "a", Model = "two", Effort = "xhigh" };
Check(ModelChoice.From(settings).Count == 2, "only selected models");
Check(settings.EnvironmentOverlay()["OPENAI_REASONING_EFFORT"] == "xhigh", "extreme reasoning");
Check(settings.EnvironmentOverlay()["OPENAI_API_KEY"] == "fixture-key", "independent group key");
settings.Model = "unselected";
try { settings.EnvironmentOverlay(); throw new Exception("accepted unselected model"); } catch (InvalidOperationException) { count++; }
var c = new Conversation(); c.Begin("原问题"); c.Apply(Event("{\"t\":\"delta\",\"attempt_id\":\"a\",\"text\":\"bad\",\"channel\":\"content\"}"));
c.Apply(Event("{\"t\":\"attempt\",\"attempt_id\":\"a\",\"discard\":true}"));
Check(c.Entries.Count == 1, "discarded attempt not displayed");
c.Apply(Event("{\"t\":\"llm_failure\",\"msg\":\"failure\"}")); c.Apply(Event("{\"t\":\"task_end\"}"));
Check(c.Failed && !c.Running && c.LastRequest == "原问题", "retry original request");
var cancelled = new Conversation(); cancelled.Begin("cancel"); cancelled.Apply(Event("""{"t":"task_end","cancelled":true}"""));
Check(!cancelled.Running && cancelled.Progress == "已停止，可继续研究", "cancelled task is not shown as complete");
c.Apply(Event("{\"t\":\"turn_text\",\"ai_text\":null,\"thinking\":null}"));
Check(c.Entries.All(x => x.Text != "null"), "null never rendered");
c.Apply(Event("{\"t\":\"final\",\"text\":\"# Report\\n\\nResult\"}"));
Check(c.Report == "# Report\n\nResult", "report export keeps markdown");
Check(new Conversation().ResearchMode("agent_team") == "agent_team", "new research uses selected mode");
c.Apply(Event("""{"t":"hello","session_id":"fixture-session","mode":"agent_team"}"""));
Check(c.ResearchMode("react") == "agent_team", "engine hello is authoritative for session mode");
var restored = JsonSerializer.Deserialize<Conversation>(JsonSerializer.Serialize(c))!;
Check(restored.ResearchMode("react") == "agent_team", "mode survives chat save and restore");
foreach (var savedMode in new[] { "react", "agent_team" })
{
    var legacy = JsonSerializer.Deserialize<Conversation>($$"""{"SessionId":"20261201-120000+0800-{{savedMode}}-abcd"}""")!;
    Check(legacy.ResearchMode(savedMode == "react" ? "agent_team" : "react") == savedMode, "old chat mode migration");
}
var row = RichText.Cells(@"| A\|B | `x|y` | $|x|$ |");
Check(row.Length == 3 && row[0] == @"A\|B", "protected table pipes");
var table = RichText.Parse("| A | B |\n| --- | ---: |\n| short |\n| a | b | extra |")[0];
Check(table.Rows![1].Length == 2 && table.Rows[1][1] == "" && table.Rows[2][1] == "b", "consistent column count");
Check(table.Alignments![1] == 1, "right alignment");
Check(RichText.Parse("\\[\n\\frac{1}{2}\n\\]")[0].Kind == "math", "display formula");
Check(RichText.Parse("$$unfinished")[0].Kind == "text", "incomplete formula preserved");
var inline = RichText.Inline(@"inline $x^2$ and \(\alpha\) and `$code$` and \$20");
Check(inline.Count(x => x.Kind == "math") == 2 && inline.Any(x => x.Kind == "code" && x.Text == "$code$"), "inline math and code");
Check(RichText.Inline("$20 and $30").All(x => x.Kind != "math"), "currency");
Check(RichText.Cells("| Price | $20 | $30 |").Length == 3, "currency must not merge columns");
Check(RichText.Cells("| `unclosed | $unfinished | end |").Length == 3, "unclosed spans must not merge columns");
Check(RichText.Inline("$2$").Single().Kind == "math", "numeric math");
Check(RichText.Inline("$20-$30").All(x => x.Kind != "math"), "currency range");
Check(RichText.Inline(@"\(\frac{a}").Single().Text == @"\(\frac{a}", "partial math keeps backslashes");
Check(RichText.Inline("``x`y``").Single().Text == "x`y", "exact inline code delimiter");
var start = BundledRuntime.StartInfo(Path.GetFullPath("space & 中文/python.exe"));
Check(start.FileName.EndsWith("python.exe") && !start.Arguments.Contains("fixture-key"), "native launch, no key in argv");
Check(start.Environment["FRONTIER_AGENT_CODEX_BIN"]!.EndsWith("codex.exe"), "bundled Codex path");
Check(start.Environment["PYTHONHOME"]!.StartsWith(BundledRuntime.Root), "private Python environment");
// Login inherits console streams. Process.Start rejects encoding overrides
// unless those streams are redirected, so exercise a real interactive launch.
var loginStart = BundledRuntime.StartInfo(OperatingSystem.IsWindows()
    ? Path.Combine(Environment.SystemDirectory, "cmd.exe") : "/bin/sh", interactive: true);
loginStart.ArgumentList.Add(OperatingSystem.IsWindows() ? "/c" : "-c");
loginStart.ArgumentList.Add("exit 0");
using (var loginChild = Process.Start(loginStart) ?? throw new Exception("login console did not start"))
{
    await loginChild.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(10));
    Check(loginChild.ExitCode == 0, "actual interactive login process launch");
}
var oldSettings = JsonSerializer.Deserialize<Settings>("""{"Distribution":"Ubuntu","Repository":"~/FrontierAgent","Workspace":"~/FA-Workspace","CodexExecutable":"/usr/bin/codex"}""")!;
oldSettings.MigrateLegacyPaths();
Check(oldSettings.Workspace == Settings.DefaultWorkspace && oldSettings.CodexExecutable == "", "legacy settings migrate without altering model groups");
Environment.SetEnvironmentVariable("OPENAI_API_KEY", "fixture-key");
var browserStart = BrowserHost.StartInfo(Path.GetFullPath("ego-browser.exe"), "run");
Check(!browserStart.Environment.ContainsKey("OPENAI_API_KEY"), "browser does not inherit API keys");
Check(browserStart.ArgumentList.Single() == "nodejs", "fixed browser verb");
if (OperatingSystem.IsWindows())
{
    var root = Path.Combine(Path.GetTempPath(), "FA browser 中文 & % space " + Guid.NewGuid()); Directory.CreateDirectory(root);
    try
    {
        var exe = Path.Combine(root, "ego-browser.cmd");
        File.WriteAllText(exe, "@echo off\r\nif \"%1\"==\"skill\" (echo [ego-browser:skill] end of guide) else (\"%SYSTEMROOT%\\System32\\more.com\")\r\n");
        using var host = new BrowserHost { Executable = exe };
        var guide = await host.InvokeAsync("skill-test", "skill", "", 5);
        Check(guide.Contains("[ego-browser:skill] end of guide"), "actual Windows cmd path");
        var output = await host.InvokeAsync("stdin-test", "run", "console.log('A & % !');\n", 5);
        Check(output.Contains("console.log('A & % !');"), "script passed through stdin");
    }
    finally { Directory.Delete(root, true); }
}
Console.WriteLine($"PASS: {count} Windows core checks");
