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
    public static List<Conversation> Conversations() => Directory.Exists(Root)
        ? Directory.EnumerateFiles(Root, "chat-*.json").OrderByDescending(File.GetLastWriteTimeUtc)
            .Select(ReadConversation).OfType<Conversation>().ToList() : [];
    private static Conversation? ReadConversation(string path)
    {
        try { return JsonSerializer.Deserialize<Conversation>(File.ReadAllText(path)); }
        catch (JsonException) { return null; }
    }
    public static void Save(Conversation c) => Atomic(Path.Combine(Root, $"chat-{c.Id}.json"), JsonSerializer.SerializeToUtf8Bytes(c));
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
