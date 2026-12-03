using System.Diagnostics;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Windows.Threading;
namespace EasyInput.Clipboard.App;

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        if (!OperatingSystem.IsWindows()) return 2; bool demo = args.Contains("--demo"), selfTest = args.Contains("--self-test"), uiTest = args.Contains("--self-test-ui");
        if (selfTest) { var root = Path.Combine(Path.GetTempPath(), "EasyInputClipboard-selftest-" + Guid.NewGuid()); try { var store = new LocalStore(root); store.LoadSettings(); store.SaveSettings(StableSettings.Default()); return store.LoadSettings().Workbench.Steps.Count == 8 ? 0 : 1; } catch { return 1; } finally { if (Directory.Exists(root)) Directory.Delete(root, true); } }
        using var mutex = new Mutex(true, @"Local\EasyInputClipboard" + (demo ? "-Demo" : ""), out var first);
        var user = WindowsIdentity.GetCurrent().User?.Value ?? Environment.UserName; var identity = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(user)))[..16]; var pipe = $"EasyInputClipboard-{identity}-{Process.GetCurrentProcess().SessionId}" + (demo ? "-Demo" : "");
        if (!first) { if (uiTest) return 2; InstanceActivation.NotifyAsync(pipe, default).GetAwaiter().GetResult(); return 0; }
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown }; Controller? controller = null; InstanceActivation? activation = null;
        app.DispatcherUnhandledException += (_, e) => { e.Handled = true; if (uiTest) { Console.Error.WriteLine(e.Exception.GetType().Name); app.Shutdown(1); } else if (controller?.Closing != true) Ui.Error(e.Exception); };
        try
        {
            controller = new Controller(app, demo); activation = new(pipe, () => { if (!app.Dispatcher.HasShutdownStarted) app.Dispatcher.BeginInvoke(() => { if (!controller.Closing) controller.Show(); }); }); activation.Start(CancellationToken.None);
            if (uiTest)
            {
                var timeout = new DispatcherTimer { Interval = TimeSpan.FromSeconds(12) }; timeout.Tick += (_, _) => { timeout.Stop(); app.Shutdown(1); }; timeout.Start(); app.Dispatcher.BeginInvoke(async () =>
                {
                    try
                    {
                        if (controller.BoardVisible) throw new InvalidOperationException("Startup must stay in tray.");
                        for (int n = 0; n < 3; n++) { var start = new ProcessStartInfo(Environment.ProcessPath!) { UseShellExecute = false }; using var second = Process.Start(start) ?? throw new InvalidOperationException(); await second.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(3)); if (second.ExitCode != 0) throw new InvalidOperationException("Second launch failed."); }
                        if (controller.BoardVisible) throw new InvalidOperationException("Standby reactivation must remain hidden.");
                        controller.DemoMode(); if (!controller.BoardVisible) throw new InvalidOperationException("Mode entry did not show board.");
                        controller.DemoMode(); if (controller.BoardVisible) throw new InvalidOperationException("Mode exit did not hide board.");
                        controller.DemoMode(); await controller.Quit(confirmed: true); if (!controller.Closing) throw new InvalidOperationException("Quit waited indefinitely for device acknowledgement."); timeout.Stop();
                    }
                    catch (Exception ex) { Console.Error.WriteLine(ex.GetType().Name + ": " + ex.Message); timeout.Stop(); app.Shutdown(1); }
                });
            }
            return app.Run();
        }
        catch (Exception ex) { if (uiTest) Console.Error.WriteLine(ex.GetType().Name); else Ui.Error(ex); return 1; }
        finally { activation?.DisposeAsync().AsTask().GetAwaiter().GetResult(); controller?.Dispose(); }
    }
}
