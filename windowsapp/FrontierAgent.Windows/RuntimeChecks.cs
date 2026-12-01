using System.Text.Json;
using FrontierAgent.Core;

namespace FrontierAgent.Windows;

internal static class RuntimeChecks
{
    public static async Task<int> RunAsync(string output)
    {
        Directory.CreateDirectory(output);
        try
        {
            var settings = new Settings { Workspace = Path.Combine(Path.GetFullPath(output), "研究 & space") };
            settings.Groups.Add(new() { Id = "fixture", BaseUrl = "http://127.0.0.1:1/v1", ApiKey = "fixture-key", Models = ["fixture"] });
            settings.GroupId = "fixture"; settings.Model = "fixture";
            foreach (var mode in new[] { "react", "agent_team" })
            {
                settings.Mode = mode;
                await using var bridge = new BridgeProcess();
                var hello = new TaskCompletionSource<bool>();
                var pong = new TaskCompletionSource<bool>();
                var exit = new TaskCompletionSource<int>();
                var events = new List<JsonElement>();
                var diagnostic = new System.Collections.Concurrent.ConcurrentQueue<string>();
                bridge.Diagnostic += diagnostic.Enqueue;
                bridge.Event += e =>
                {
                    lock (events) events.Add(e);
                    if (e.Text("t") == "hello") hello.TrySetResult(true);
                    if (e.Text("t") == "pong" && e.Text("echo") == "中文") pong.TrySetResult(true);
                    if (e.Text("t") == "error") hello.TrySetException(new Exception(e.Text("msg")));
                };
                bridge.Exited += code => { exit.TrySetResult(code); hello.TrySetResult(false); pong.TrySetResult(false); };
                await bridge.StartAsync(settings, new());
                // Queued immediately after config, so buffered-pipe regressions fail.
                await bridge.SendAsync(new { t = "ping", echo = "中文" });
                if (!await hello.Task.WaitAsync(TimeSpan.FromSeconds(40)) || !await pong.Task.WaitAsync(TimeSpan.FromSeconds(10)))
                    throw new Exception("Bundled bridge did not answer hello/ping.");
                await bridge.SendAsync(new { t = "shutdown" });
                var exitCode = await exit.Task.WaitAsync(TimeSpan.FromSeconds(15));
                if (exitCode != 0) throw new Exception($"Bridge exited with error {exitCode}: {string.Join('\n', diagnostic)}");
                lock (events)
                {
                    var text = JsonSerializer.Serialize(events);
                    if (text.Contains("fixture-key")) throw new Exception("Credential appeared in protocol.");
                    File.WriteAllText(Path.Combine(output, mode + ".json"), text);
                }
            }
            await using var probe = new BridgeProcess();
            var ready = new TaskCompletionSource<bool>();
            probe.Event += e => { if (e.Text("t") == "probe") ready.TrySetResult(e.Flag("ok")); };
            probe.Exited += _ => ready.TrySetResult(false);
            await probe.StartAsync(settings, new(), true);
            if (!await ready.Task.WaitAsync(TimeSpan.FromSeconds(40))) throw new Exception("Runtime probe failed.");
            File.WriteAllText(Path.Combine(output, "runtime-result.txt"), "PASS: installed FA bridge, both workflows, ping, shutdown, bundled Codex/Bash probe");
            return 0;
        }
        catch (Exception e)
        {
            File.WriteAllText(Path.Combine(output, "runtime-error.txt"), e.ToString());
            return 1;
        }
    }
}
