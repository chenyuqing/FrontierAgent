using System.Diagnostics;
using System.Text;

namespace FrontierAgent.Core;

public static class BundledRuntime
{
    public static string Root => Path.Combine(AppContext.BaseDirectory, "Runtime");
    public static string Python => Path.Combine(Root, "python", "python.exe");
    public static string Codex(string configured = "")
    {
        var path = configured.Trim();
        if (path.Length == 0) path = Path.Combine(Root, "codex", "bin", "codex.exe");
        if (!Path.IsPathFullyQualified(path) || !File.Exists(path) || !Path.GetExtension(path).Equals(".exe", StringComparison.OrdinalIgnoreCase))
            throw new IOException("Codex CLI 不存在，请重新安装完整安装包，或填写 codex.exe 的完整路径。");
        return path;
    }

    public static ProcessStartInfo StartInfo(string executable)
    {
        var start = new ProcessStartInfo(executable)
        {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false),
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
            WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)
        };
        // GUI model credentials are sent over stdin. Ambient Python configuration
        // or a developer's .env must not override the installed application.
        var allowed = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        { "PATH", "PATHEXT", "SYSTEMROOT", "WINDIR", "COMSPEC", "TEMP", "TMP",
          "USERPROFILE", "LOCALAPPDATA", "APPDATA", "HOMEDRIVE", "HOMEPATH",
          "USERNAME", "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "SSL_CERT_FILE" };
        foreach (var key in start.Environment.Keys.ToArray())
            if (!allowed.Contains(key)) start.Environment.Remove(key);
        start.Environment["PATH"] = string.Join(Path.PathSeparator, new[] {
            Path.Combine(Root, "python"), Path.Combine(Root, "python", "Scripts"),
            Path.Combine(Root, "git", "cmd"), Path.Combine(Root, "git", "usr", "bin"),
            Path.Combine(Root, "git", "mingw64", "bin"), Path.Combine(Root, "codex", "codex-path"),
            start.Environment.TryGetValue("PATH", out var inheritedPath) ? inheritedPath ?? "" : "" });
        start.Environment["PYTHONHOME"] = Path.Combine(Root, "python");
        start.Environment["PYTHONUTF8"] = "1";
        start.Environment["PYTHONIOENCODING"] = "utf-8";
        start.Environment["PYTHONUNBUFFERED"] = "1";
        start.Environment["PYTHONDONTWRITEBYTECODE"] = "1";
        start.Environment["PYTHONNOUSERSITE"] = "1";
        start.Environment["FRONTIER_AGENT_BASH_BIN"] = Path.Combine(Root, "git", "usr", "bin", "bash.exe");
        start.Environment["FRONTIER_AGENT_CODEX_BIN"] = Path.Combine(Root, "codex", "bin", "codex.exe");
        start.Environment["CODEX_HOME"] = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".codex");
        return start;
    }

    public static ProcessStartInfo BridgeStart()
    {
        if (!File.Exists(Python)) throw new IOException("内置 FA 运行时缺失，请重新安装完整安装包。");
        var start = StartInfo(Python);
        start.ArgumentList.Add("-s");
        start.ArgumentList.Add(Path.Combine(AppContext.BaseDirectory, "Bridge", "native_bootstrap.py"));
        return start;
    }

    public static void Login(string configured)
    {
        var start = StartInfo(Codex(configured));
        start.CreateNoWindow = false;
        start.RedirectStandardInput = start.RedirectStandardOutput = start.RedirectStandardError = false;
        start.ArgumentList.Add("login");
        start.ArgumentList.Add("--device-auth");
        Process.Start(start)?.Dispose();
    }

    public static async Task<string> LoginStatusAsync(string configured)
    {
        var start = StartInfo(Codex(configured));
        start.ArgumentList.Add("login"); start.ArgumentList.Add("status");
        using var child = Process.Start(start) ?? throw new IOException("Codex 无法启动。");
        child.StandardInput.Close();
        var stdout = child.StandardOutput.ReadToEndAsync();
        var stderr = child.StandardError.ReadToEndAsync();
        try
        {
            await child.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(15));
            await Task.WhenAll(stdout, stderr);
            // CLI status may include a masked credential: the UI needs only status.
            return child.ExitCode == 0 ? "Codex 已登录，可使用 codex_cli 模型组。" : "Codex 尚未登录，请点击“登录 Codex”。";
        }
        finally { if (!child.HasExited) child.Kill(entireProcessTree: true); }
    }
}
