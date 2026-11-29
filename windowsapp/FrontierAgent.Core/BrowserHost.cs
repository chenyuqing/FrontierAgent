using System.Diagnostics;
using System.Text;

namespace FrontierAgent.Core;

public sealed class BrowserHost : IDisposable
{
    private readonly Dictionary<string, CancellationTokenSource> pending = [];
    private readonly SemaphoreSlim gate = new(1);
    public string Executable { get; set; } = "";
    public void Cancel(string id) { lock (pending) { if (pending.TryGetValue(id, out var c)) c.Cancel(); } }
    public void Dispose() { lock (pending) { foreach (var c in pending.Values) c.Cancel(); } }
    public static string Find(string configured)
    {
        if (configured.Length > 0)
        {
            if (Path.IsPathFullyQualified(configured) && File.Exists(configured)) return configured;
            throw new IOException("指定的 ego-browser 命令不存在。请填写完整路径。");
        }
        foreach (var folder in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator))
            foreach (var suffix in new[] { ".exe", ".cmd", ".bat", "" })
            {
                var path = Path.Combine(folder.Trim('"'), "ego-browser" + suffix);
                if (File.Exists(path)) return Path.GetFullPath(path);
            }
        throw new IOException("未找到 ego-browser，请安装 Windows 版 ego lite 并重启 FA。");
    }

    public static ProcessStartInfo StartInfo(string executable, string action)
    {
        if (action is not ("skill" or "run")) throw new ArgumentException("不支持的浏览器操作");
        var verb = action == "skill" ? "skill" : "nodejs";
        var start = new ProcessStartInfo(executable)
        {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true,
            RedirectStandardOutput = true, RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8
        };
        var allowed = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        { "PATH", "PATHEXT", "USER", "USERNAME", "LOGNAME", "LANG", "LC_ALL", "TMPDIR", "TMP", "TEMP",
          "SYSTEMROOT", "WINDIR", "COMSPEC", "LOCALAPPDATA", "APPDATA", "USERPROFILE", "HOMEDRIVE", "HOMEPATH" };
        foreach (var key in start.Environment.Keys.ToArray()) if (!allowed.Contains(key)) start.Environment.Remove(key);
        if (Path.GetExtension(executable).ToLowerInvariant() is ".cmd" or ".bat")
        {
            if (executable.IndexOfAny(['\r', '\n', '"']) >= 0) throw new IOException("无效浏览器路径");
            start.FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "cmd.exe");
            start.Environment["FA_EGO_CLI_PATH"] = '"' + Path.GetFullPath(executable) + '"';
            // Script text never appears in this shell command; only a fixed verb.
            start.Arguments = $"/d /v:off /s /c %FA_EGO_CLI_PATH% {verb}";
        }
        else start.ArgumentList.Add(verb);
        return start;
    }

    public async Task<string> InvokeAsync(string id, string action, string script, int timeout)
    {
        using var cancel = new CancellationTokenSource(TimeSpan.FromSeconds(Math.Clamp(timeout, 1, 120)));
        lock (pending) pending.Add(id, cancel);
        var acquired = false;
        try
        {
            await gate.WaitAsync(cancel.Token); acquired = true;
            using var child = Process.Start(StartInfo(Find(Executable), action)) ?? throw new IOException("浏览器无法启动");
            try
            {
                var stdout = child.StandardOutput.ReadToEndAsync(cancel.Token);
                var stderr = child.StandardError.ReadToEndAsync(cancel.Token);
                await child.StandardInput.WriteAsync((action == "run" ? script : "").AsMemory(), cancel.Token);
                child.StandardInput.Close();
                await child.WaitForExitAsync(cancel.Token);
                var output = await stdout + "\n" + await stderr;
                return child.ExitCode == 0 ? output : $"ego-browser failed (exit {child.ExitCode})\n{output}";
            }
            finally { if (!child.HasExited) { child.Kill(entireProcessTree: true); await child.WaitForExitAsync(); } }
        }
        catch (OperationCanceledException) { return "ego-browser timed out or was cancelled. Inspect the SAME TaskSpace before continuing."; }
        catch (Exception e) when (e is IOException or System.ComponentModel.Win32Exception or ArgumentException)
        { return "ego-browser unavailable: " + e.Message; }
        finally
        {
            lock (pending) pending.Remove(id);
            if (acquired) gate.Release();
        }
    }
}
