using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace FrontierAgent.Windows;
internal static class RenderChecks
{
    internal const string Sample = "# 研究结果 · 数学与表格\n\n行内公式 $E=mc^2$ 与 \\(\\alpha+\\beta\\) 保持文字基线。\n\n$$\n\\frac{-b+\\sqrt{b^2-4ac}}{2a}\n$$\n\n| 项目 | 数值 | 说明 |\n| :--- | ---: | :---: |\n| 分式 | $\\frac{1}{2}$ | 同列对齐 |\n| `x|y` | 12.5 | 转义 A\\|B |\n| 缺列 |\n\n```python\nvalue = '$literal$'\nprint(value)\n```\n\n- 支持 **重点**、*斜体*和[来源](https://example.com)\n\\[\\sum_{i=1}^{n}i=\\frac{n(n+1)}{2}\\]";
    public static int Run(string output)
    {
        Directory.CreateDirectory(output);
        foreach (var width in new[] { 420, 760, 1100 })
        {
            var content = new Border { Background = Brushes.White, Padding = new Thickness(20), Child = Markdown.View(Sample) };
            content.Measure(new Size(width, double.PositiveInfinity)); content.Arrange(new Rect(0, 0, width, content.DesiredSize.Height)); content.UpdateLayout();
            if (content.ActualHeight <= 200 || content.ActualHeight > 5000) throw new InvalidOperationException("Invalid content height");
            var bitmap = new RenderTargetBitmap(width, (int)Math.Ceiling(content.ActualHeight), 96, 96, PixelFormats.Pbgra32); bitmap.Render(content);
            var encoder = new PngBitmapEncoder(); encoder.Frames.Add(BitmapFrame.Create(bitmap)); using var file = File.Create(Path.Combine(output, $"rich-text-{width}.png")); encoder.Save(file);
        }
        if (Markdown.Formula(@"\frac{1}{2}", true) is not Image) throw new InvalidOperationException("Native math rendering failed");
        var settings = new Core.Settings { Groups = [new() { Name = "fixture", ApiKey = "fixture-secret", Models = ["test"] }] };
        // DPAPI round-trip, with preservation of any pre-existing user settings.
        var prior = File.Exists(Store.SettingsPath) ? File.ReadAllBytes(Store.SettingsPath) : null;
        try
        {
            Store.SaveSettings(settings);
            if (System.Text.Encoding.UTF8.GetString(File.ReadAllBytes(Store.SettingsPath)).Contains("fixture-secret")) throw new InvalidOperationException("Plaintext key");
            if (Store.LoadSettings().Groups[0].ApiKey != "fixture-secret") throw new InvalidOperationException("DPAPI roundtrip");
        }
        finally { if (prior is null) File.Delete(Store.SettingsPath); else File.WriteAllBytes(Store.SettingsPath, prior); }
        File.WriteAllText(Path.Combine(output, "result.txt"), "PASS: 3 native WPF layouts, formula rendering, DPAPI secret roundtrip\n");
        return 0;
    }
}
