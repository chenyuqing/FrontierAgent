using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace FrontierAgent.Windows;

internal static class Controls
{
    public static readonly SolidColorBrush Accent = new(Color.FromRgb(174, 76, 43));
    public static Button Button(string text, Action click)
    {
        var b = new Button { Content = text, Padding = new Thickness(12, 7, 12, 7), Margin = new Thickness(0, 0, 8, 8), MinHeight = 34, Background = Brushes.White, BorderBrush = new SolidColorBrush(Color.FromRgb(216, 215, 210)), Foreground = Accent, BorderThickness = new Thickness(1), Cursor = System.Windows.Input.Cursors.Hand };
        b.Click += (_, _) => click(); return b;
    }
    public static TextBlock Label(string text, double size = 14) => new() { Text = text, FontSize = size, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 6, 0, 8) };
    public static TextBox Field(Panel panel, string name, string value, bool multiline = false)
    {
        panel.Children.Add(Label(name));
        var box = new TextBox { Text = value, Padding = new Thickness(8), MinWidth = 160, AcceptsReturn = multiline, MinHeight = multiline ? 80 : 34, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 8) };
        panel.Children.Add(box); return box;
    }
    public static ComboBox Picker(Panel panel, string name, IEnumerable<string> items, string selected)
    {
        panel.Children.Add(Label(name));
        var box = new ComboBox { ItemsSource = items, SelectedItem = selected, Padding = new Thickness(8), Margin = new Thickness(0, 0, 0, 8) };
        panel.Children.Add(box); return box;
    }
    public static void Error(Window owner, Exception e) => MessageBox.Show(owner, e.Message, "FA", MessageBoxButton.OK, MessageBoxImage.Information);
    public static void Copy(string text) { try { Clipboard.SetText(text); } catch (System.Runtime.InteropServices.COMException) { } }
}
