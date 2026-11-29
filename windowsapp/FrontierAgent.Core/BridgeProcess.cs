using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace FrontierAgent.Core;

public sealed class BridgeProcess : IAsyncDisposable
{
    private readonly SemaphoreSlim writeLock = new(1);
    private Process? process;
    private Task? drain;
    public event Action<JsonElement>? Event;
    public event Action<string>? Diagnostic;
    public event Action<int>? Exited;
    public bool Alive => process is { HasExited: false };

    public static ProcessStartInfo WslStart(string distribution, string bootstrap)
    {
        if (string.IsNullOrWhiteSpace(distribution) || distribution.IndexOfAny(['\r', '\n', '\0']) >= 0)
            throw new InvalidOperationException("请选择 WSL 发行版。");
        var start = new ProcessStartInfo("wsl.exe")
        {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
            StandardInputEncoding = new UTF8Encoding(false)
        };
        foreach (var arg in new[] { "--distribution", distribution, "--exec", "python3", "-u", "-c", bootstrap })
            start.ArgumentList.Add(arg);
        return start;
    }

    public async Task StartAsync(Settings settings, Conversation conversation, string bootstrap, bool probe = false)
    {
        if (Alive) throw new InvalidOperationException("已有研究进程。");
        var env = probe ? new Dictionary<string, string>() : settings.EnvironmentOverlay();
        process = Process.Start(WslStart(conversation.Distribution.Length > 0 ? conversation.Distribution : settings.Distribution, bootstrap))
            ?? throw new IOException("无法启动 WSL。请安装 WSL2 和 Ubuntu。");
        drain = ReadAsync(process);
        await SendAsync(new
        {
            repository = settings.Repository, workspace = conversation.Workspace.Length > 0 ? conversation.Workspace : settings.Workspace,
            mode = settings.Mode, resume = conversation.SessionId, environment = env, probe
        });
    }

    public async Task SendAsync(object command)
    {
        await writeLock.WaitAsync();
        try
        {
            if (process is null || process.HasExited) throw new IOException("研究引擎未连接。");
            await process.StandardInput.WriteLineAsync(JsonSerializer.Serialize(command));
            await process.StandardInput.FlushAsync();
        }
        finally { writeLock.Release(); }
    }

    private async Task ReadAsync(Process child)
    {
        var stderr = Task.Run(async () =>
        {
            while (await child.StandardError.ReadLineAsync() is { } line) Diagnostic?.Invoke(line);
        });
        try
        {
            while (await child.StandardOutput.ReadLineAsync() is { } line)
            {
                try
                {
                    using var doc = JsonDocument.Parse(line);
                    Event?.Invoke(doc.RootElement.Clone());
                }
                catch (JsonException) { Diagnostic?.Invoke("研究引擎返回了无法解析的数据；请检查运行环境版本。"); }
            }
            await stderr;
            await child.WaitForExitAsync();
        }
        finally { Exited?.Invoke(child.HasExited ? child.ExitCode : -1); }
    }

    public async ValueTask DisposeAsync()
    {
        if (process is null) return;
        if (!process.HasExited)
        {
            try { await SendAsync(new { t = "shutdown" }); process.StandardInput.Close(); }
            catch (IOException) { }
            try { await process.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(5)); }
            catch (TimeoutException) { process.Kill(entireProcessTree: true); }
        }
        if (drain is not null)
        {
            try { await drain.WaitAsync(TimeSpan.FromSeconds(3)); } catch (TimeoutException) { }
        }
        process.Dispose(); process = null;
    }
}
