using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using FrontierAgent.Core;

namespace FrontierAgent.Windows;

internal static class Store
{
    internal static string Root { get; set; } = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "FrontierAgent");
    public static string SettingsPath => Path.Combine(Root, "settings.protected");
    public static Settings LoadSettings()
    {
        Directory.CreateDirectory(Root);
        var settings = File.Exists(SettingsPath) ? JsonSerializer.Deserialize<Settings>(Protect(File.ReadAllBytes(SettingsPath), false)) ?? new() : new();
        settings.MigrateLegacyPaths();
        return settings;
    }
    public static void SaveSettings(Settings settings) => Atomic(SettingsPath, Protect(JsonSerializer.SerializeToUtf8Bytes(settings), true));
    internal sealed record Summary(string Id, string Title, long Modified, long Size)
    {
        public override string ToString() => Title;
    }

    private static string ChatPath(string id) => Path.Combine(Root, $"chat-{Guid.ParseExact(id, "N"):N}.json");
    private static string IndexPath(string id) => Path.Combine(Root, $"summary-{id}.json");

    public static List<Summary> Conversations()
    {
        var items = new List<Summary>();
        if (!Directory.Exists(Root)) return items;
        foreach (var path in Directory.EnumerateFiles(Root, "chat-*.json"))
        {
            var id = Path.GetFileNameWithoutExtension(path)[5..];
            if (!Guid.TryParseExact(id, "N", out _)) continue;
            var info = new FileInfo(path);
            Summary? item = null;
            try { if (File.Exists(IndexPath(id))) item = JsonSerializer.Deserialize<Summary>(File.ReadAllBytes(IndexPath(id))); }
            catch (JsonException) { }
            if (item == null || item.Id != id || item.Modified != info.LastWriteTimeUtc.Ticks || item.Size != info.Length)
            {
                try { item = WriteSummary(Read(id), info); }
                catch (JsonException) { continue; }
            }
            items.Add(item);
        }
        return items.OrderByDescending(x => x.Modified).ToList();
    }

    private static Conversation Read(string id)
    {
        var c = JsonSerializer.Deserialize<Conversation>(File.ReadAllBytes(ChatPath(id)));
        if (c == null || c.Id != id) throw new JsonException("会话标识不匹配");
        return c;
    }

    public static Conversation Open(string id)
    {
        var c = Read(id);
        if (c.Running) { c.MarkInterrupted(); Save(c); }
        return c;
    }

    public static Summary Save(Conversation c)
    {
        var path = ChatPath(c.Id);
        Atomic(path, JsonSerializer.SerializeToUtf8Bytes(c));
        return WriteSummary(c, new FileInfo(path));
    }

    private static Summary WriteSummary(Conversation c, FileInfo info)
    {
        var title = c.Entries.Count == 0 && c.Draft.Length > 0 ? "草稿 · " + c.Draft.Trim()[..Math.Min(28, c.Draft.Trim().Length)] : c.Title;
        var item = new Summary(c.Id, title, info.LastWriteTimeUtc.Ticks, info.Length);
        Atomic(IndexPath(c.Id), JsonSerializer.SerializeToUtf8Bytes(item));
        return item;
    }
    private static void Atomic(string path, byte[] data)
    {
        Directory.CreateDirectory(Root); File.WriteAllBytes(path + ".tmp", data); File.Move(path + ".tmp", path, true);
    }
    [StructLayout(LayoutKind.Sequential)] private struct Blob { public int Size; public IntPtr Data; }
    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptProtectData(ref Blob input, string? description, IntPtr entropy, IntPtr reserved, IntPtr prompt, int flags, out Blob output);
    [DllImport("crypt32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptUnprotectData(ref Blob input, IntPtr description, IntPtr entropy, IntPtr reserved, IntPtr prompt, int flags, out Blob output);
    [DllImport("kernel32.dll")] private static extern IntPtr LocalFree(IntPtr p);
    private static byte[] Protect(byte[] data, bool encrypt)
    {
        var input = new Blob { Size = data.Length, Data = Marshal.AllocHGlobal(data.Length) };
        try
        {
            Marshal.Copy(data, 0, input.Data, data.Length);
            Blob output;
            var ok = encrypt ? CryptProtectData(ref input, "FA settings", IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 1, out output)
                : CryptUnprotectData(ref input, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 1, out output);
            if (!ok) throw new IOException("无法读取 Windows 账户加密的设置。请使用原 Windows 账户。");
            try { var result = new byte[output.Size]; Marshal.Copy(output.Data, result, 0, result.Length); return result; }
            finally { LocalFree(output.Data); }
        }
        finally { Marshal.FreeHGlobal(input.Data); }
    }
}
