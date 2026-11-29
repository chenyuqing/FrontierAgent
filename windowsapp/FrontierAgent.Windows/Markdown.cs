using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Text.RegularExpressions;
using FrontierAgent.Core;
using WpfMath;
using WpfMath.Parsers;
using WpfMath.Rendering;
using XamlMath;

namespace FrontierAgent.Windows;

internal static class Markdown
{
    public static FrameworkElement View(string source)
    {
        var root = new StackPanel();
        foreach (var b in RichText.Parse(source))
        {
            if (b.Kind == "table")
            {
                var grid = new Grid(); var rows = b.Rows!; var aligns = b.Alignments!;
                for (int c=0; c < aligns.Length; c++) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Clamp(rows.Max(r => r[c].Length) * 8 + 28, 140, 280)) });
                for (int r=0; r < rows.Length; r++)
                {
                    grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                    for (int c=0; c < aligns.Length; c++)
                    {
                        var cell = Text(rows[r][c]); cell.FontSize = 14;
                        cell.TextAlignment = aligns[c] == 1 ? TextAlignment.Right : aligns[c] == 0 ? TextAlignment.Center : TextAlignment.Left;
                        if (r == 0) cell.FontWeight = FontWeights.SemiBold;
                        var border = new Border { Child = cell, Padding = new Thickness(10), BorderThickness = new Thickness(.5), BorderBrush = Brushes.LightGray, Background = r == 0 ? new SolidColorBrush(Color.FromRgb(238, 235, 230)) : r%2 == 0 ? Brushes.WhiteSmoke : Brushes.White };
                        Grid.SetColumn(border, c); Grid.SetRow(border, r); grid.Children.Add(border);
                    }
                }
                root.Children.Add(new ScrollViewer { Content = grid, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, Margin = new Thickness(0, 8, 0, 12) });
            }
            else if (b.Kind == "math" || b.Kind.StartsWith("code:"))
            {
                FrameworkElement body = b.Kind == "math" ? Formula(b.Text, true) : new TextBox { Text = b.Text, IsReadOnly = true, FontFamily = new FontFamily("Cascadia Mono, Consolas"), FontSize = 14, BorderThickness = new Thickness(0), Background = Brushes.Transparent, AcceptsReturn = true };
                var box = new StackPanel { Margin = new Thickness(10) };
                var copy = Controls.Button(b.Kind == "math" ? "复制公式" : "复制代码", () => Controls.Copy(b.Text));
                copy.HorizontalAlignment = HorizontalAlignment.Right; box.Children.Add(copy);
                box.Children.Add(new ScrollViewer { Content = body, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled });
                root.Children.Add(new Border { Child = box, CornerRadius = new CornerRadius(8), Background = Brushes.WhiteSmoke, Margin = new Thickness(0, 6, 0, 12) });
            }
            else if (b.Kind == "rule") root.Children.Add(new Separator { Margin = new Thickness(0, 10, 0, 10) });
            else
            {
                var text = Text(b.Text); text.Margin = new Thickness(b.Kind == "quote" ? 12 : 0, 2, 0, 7);
                if (b.Kind.StartsWith('h')) { text.FontSize = b.Kind == "h1" ? 24 : b.Kind == "h2" ? 20 : 17; text.FontWeight = FontWeights.SemiBold; text.Margin = new Thickness(0, 10, 0, 8); }
                root.Children.Add(text);
            }
        }
        return root;
    }
    private static TextBlock Text(string source)
    {
        var text = new TextBlock { TextWrapping = TextWrapping.Wrap, FontSize = 15, LineStackingStrategy = LineStackingStrategy.MaxHeight };
        foreach (var p in RichText.Inline(source))
        {
            if (p.Kind == "math") text.Inlines.Add(new InlineUIContainer(Formula(p.Text, false)) { BaselineAlignment = BaselineAlignment.Center });
            else if (p.Kind == "code") text.Inlines.Add(new Run(p.Text) { FontFamily = new FontFamily("Consolas"), Background = Brushes.WhiteSmoke });
            else AddStyled(text.Inlines, p.Text);
        }
        return text;
    }
    private static void AddStyled(InlineCollection output, string source)
    {
        var tokens = Regex.Matches(source, @"\*\*(.+?)\*\*|\*([^*\n]+)\*|\[([^\]\n]+)\]\((https?://[^\s)]+)\)");
        int end = 0;
        foreach (Match m in tokens)
        {
            output.Add(new Run(Unescape(source[end..m.Index])));
            if (m.Groups[1].Success) output.Add(new Bold(new Run(m.Groups[1].Value)));
            else if (m.Groups[2].Success) output.Add(new Italic(new Run(m.Groups[2].Value)));
            else
            {
                var link = new Hyperlink(new Run(m.Groups[3].Value)) { NavigateUri = new Uri(m.Groups[4].Value) };
                link.RequestNavigate += (_, e) => { Process.Start(new ProcessStartInfo(e.Uri.AbsoluteUri) { UseShellExecute = true }); e.Handled = true; }; output.Add(link);
            }
            end = m.Index+m.Length;
        }
        output.Add(new Run(Unescape(source[end..])));
    }
    private static string Unescape(string s) => Regex.Replace(s, @"\\([\\`*_{}\[\]()#+.!|$-])", "$1");
    internal static FrameworkElement Formula(string latex, bool display)
    {
        try
        {
            if (latex.Length > 6000) throw new ArgumentException();
            var formula = WpfTeXFormulaParser.Instance.Parse(latex);
            var bitmap = formula.RenderToBitmap(WpfTeXEnvironment.Create(display ? TexStyle.Display : TexStyle.Text, display ? 20 : 16, "Segoe UI"));
            if (bitmap.Width > 12000 || bitmap.Height > 4000) throw new ArgumentException();
            var image = new Image { Source = bitmap, Stretch = Stretch.None, HorizontalAlignment = HorizontalAlignment.Left, ToolTip = latex };
            System.Windows.Automation.AutomationProperties.SetName(image, "公式：" + latex);
            return image;
        }
        catch (Exception) { return new TextBlock { Text = latex, FontFamily = new FontFamily("Consolas"), TextWrapping = TextWrapping.Wrap }; }
    }
}
