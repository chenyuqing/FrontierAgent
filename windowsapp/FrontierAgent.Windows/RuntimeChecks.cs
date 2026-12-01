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
                var conversation = new Conversation();
                var largeText = string.Concat(Enumerable.Repeat("研究资料🙂\n", 20000));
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
                    if (e.Text("t") == "hello") { conversation.Apply(e); hello.TrySetResult(true); }
                    if (e.Text("t") == "pong" && e.Text("echo") == largeText) pong.TrySetResult(true);
                    if (e.Text("t") == "error") hello.TrySetException(new Exception(e.Text("msg")));
                };
                bridge.Exited += code => { exit.TrySetResult(code); hello.TrySetResult(false); pong.TrySetResult(false); };
                await bridge.StartAsync(settings, conversation);
                try
                {
                    await bridge.SendAsync(new { t = "ping", echo = new string('资', 3 * 1024 * 1024) });
                    throw new Exception("Oversized command was accepted.");
                }
                catch (IOException e) when (e.Message.Contains("发送内容过大")) { }
                // Queued immediately after config, so buffered-pipe regressions fail.
                await bridge.SendAsync(new { t = "ping", echo = largeText });
                if (!await hello.Task.WaitAsync(TimeSpan.FromSeconds(40)) || !await pong.Task.WaitAsync(TimeSpan.FromSeconds(10)))
                    throw new Exception("Bundled bridge did not answer hello/ping.");
                await bridge.SendAsync(new { t = "shutdown" });
                var exitCode = await exit.Task.WaitAsync(TimeSpan.FromSeconds(15));
                if (exitCode != 0) throw new Exception($"Bridge exited with error {exitCode}: {string.Join('\n', diagnostic)}");
                if (conversation.Mode != mode) throw new Exception("Engine started with the wrong mode.");
                var outputs = conversation.Outputs;
                // A global preference change cannot change the existing session.
                settings.Mode = mode == "react" ? "agent_team" : "react";
                await using var resumed = new BridgeProcess();
                var resumedHello = new TaskCompletionSource<JsonElement>();
                resumed.Event += e => { if (e.Text("t") == "hello") resumedHello.TrySetResult(e); };
                resumed.Exited += code => resumedHello.TrySetException(new Exception($"Resume exited: {code}"));
                await resumed.StartAsync(settings, conversation);
                var identity = await resumedHello.Task.WaitAsync(TimeSpan.FromSeconds(40));
                if (identity.Text("session_id") != conversation.SessionId || identity.Text("mode") != mode || identity.Text("outputs_dir") != outputs)
                    throw new Exception("Resume changed the session identity, mode or output directory.");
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
            File.WriteAllText(Path.Combine(output, "runtime-result.txt"), "PASS: installed FA bridge, both workflows, large Unicode ping, shutdown, initial-session resume, bundled Codex/Bash probe");
            return 0;
        }
        catch (Exception e)
        {
            File.WriteAllText(Path.Combine(output, "runtime-error.txt"), e.ToString());
            return 1;
        }
    }
}
