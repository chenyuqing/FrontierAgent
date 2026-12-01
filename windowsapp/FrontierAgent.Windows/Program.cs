using System.Windows;
namespace FrontierAgent.Windows;
internal static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        if (args.Length == 2 && args[0] == "--runtime-check") return RuntimeChecks.RunAsync(args[1]).GetAwaiter().GetResult();
        var app = new Application();
        if (args.Length == 2 && args[0] == "--render-check")
        {
            AppDomain.CurrentDomain.UnhandledException += (_, e) =>
            {
                Directory.CreateDirectory(args[1]);
                File.WriteAllText(Path.Combine(args[1], "render-error.txt"), e.ExceptionObject.ToString());
            };
            try { return RenderChecks.Run(args[1]); }
            catch (Exception e)
            {
                Directory.CreateDirectory(args[1]);
                File.WriteAllText(Path.Combine(args[1], "render-error.txt"), e.ToString());
                return 1;
            }
        }
        app.DispatcherUnhandledException += (_, e) => { MessageBox.Show(e.Exception.Message, "FA"); e.Handled = true; };
        try { return app.Run(new MainWindow()); }
        catch (Exception e) { MessageBox.Show(e.Message, "FA 启动失败"); return 1; }
    }
}
