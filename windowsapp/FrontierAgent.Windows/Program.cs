using System.Windows;
namespace FrontierAgent.Windows;
internal static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        if (args.Length == 2 && args[0] == "--runtime-check") return RuntimeChecks.RunAsync(args[1]).GetAwaiter().GetResult();
        var app = new Application();
        app.DispatcherUnhandledException += (_, e) => { MessageBox.Show(e.Exception.Message, "FA"); e.Handled = true; };
        if (args.Length == 2 && args[0] == "--render-check")
        {
            try { return RenderChecks.Run(args[1]); }
            catch (Exception e)
            {
                Directory.CreateDirectory(args[1]);
                File.WriteAllText(Path.Combine(args[1], "render-error.txt"), e.ToString());
                return 1;
            }
        }
        try { return app.Run(new MainWindow()); }
        catch (Exception e) { MessageBox.Show(e.Message, "FA 启动失败"); return 1; }
    }
}
