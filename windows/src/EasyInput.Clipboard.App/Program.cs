using System.Security.Principal;
namespace EasyInput.Clipboard.App;

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        if (!OperatingSystem.IsWindows()) return 2;
        bool demo = args.Contains("--demo"), selfTest = args.Contains("--self-test");
        if (selfTest) { var root = Path.Combine(Path.GetTempPath(), "EasyInputClipboard-selftest-" + Guid.NewGuid()); try { var store = new LocalStore(root); store.LoadSettings(); store.SaveSettings(StableSettings.Default()); return store.LoadSettings().Workbench.Steps.Count == 8 ? 0 : 1; } catch { return 1; } finally { if (Directory.Exists(root)) Directory.Delete(root, true); } }
        using var mutex = new Mutex(true, @"Local\EasyInputClipboard" + (demo ? "-Demo" : ""), out var first);
        if (!first) { MessageBox.Show("EasyInput 已在系统托盘运行。请打开托盘图标。", "EasyInput"); return 0; }
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Controller? controller = null; app.DispatcherUnhandledException += (_, e) => { e.Handled = true; Ui.Error(e.Exception); };
        try { controller = new Controller(app, demo); app.Run(); return 0; } catch (Exception ex) { Ui.Error(ex); return 1; } finally { controller?.Dispose(); }
    }
}
