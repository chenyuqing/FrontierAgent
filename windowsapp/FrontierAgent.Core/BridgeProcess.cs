using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace FrontierAgent.Core;

public sealed class BridgeProcess : IAsyncDisposable
{
    private const int MaxCommandBytes = 16 * 1024 * 1024;
    private readonly SemaphoreSlim writeLock = new(1);
    private Process? process;
    private ProcessJob? job;
    private Task? drain;
    public event Action<JsonElement>? Event;
    public event Action<string>? Diagnostic;
    public event Action<int>? Exited;
    public bool Alive => process is { HasExited: false };

    public async Task StartAsync(Settings settings, Conversation conversation, bool probe = false)
    {
        if (Alive) throw new InvalidOperationException("已有研究进程。");
        var env = probe ? new Dictionary<string, string>() : settings.EnvironmentOverlay();
        if (!string.IsNullOrWhiteSpace(settings.CodexExecutable))
            env["FRONTIER_AGENT_CODEX_BIN"] = BundledRuntime.Codex(settings.CodexExecutable);
        if (conversation.Distribution.Length > 0 || conversation.Workspace.StartsWith('/'))
            throw new InvalidOperationException("这是旧版 WSL 会话，可查看和导出记录。请新建研究以使用内置 Windows 引擎。");
        var workspace = conversation.Workspace.Length > 0 ? conversation.Workspace : settings.Workspace;
        if (!Path.IsPathFullyQualified(workspace)) throw new InvalidOperationException("请选择研究文件夹的完整 Windows 路径。");
        process = Process.Start(BundledRuntime.BridgeStart()) ?? throw new IOException("无法启动内置研究引擎。");
        // The bootstrap waits for config before it can spawn anything.
        if (OperatingSystem.IsWindows()) job = new ProcessJob(process);
        drain = ReadAsync(process);
        await SendAsync(new
        {
            workspace,
            mode = conversation.ResearchMode(settings.Mode), resume = conversation.SessionId, environment = env, probe
        });
    }

    public async Task SendAsync(object command)
    {
        var json = JsonSerializer.Serialize(command);
        if (Encoding.UTF8.GetByteCount(json) + 1 > MaxCommandBytes)
            throw new IOException("发送内容过大，请缩短输入或将资料保存为研究文件夹中的文件。");
        await writeLock.WaitAsync();
        try
        {
            if (process is null || process.HasExited) throw new IOException("研究引擎未连接。");
            await process.StandardInput.WriteLineAsync(json);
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
        job?.Dispose(); job = null;
        process.Dispose(); process = null;
    }
}
