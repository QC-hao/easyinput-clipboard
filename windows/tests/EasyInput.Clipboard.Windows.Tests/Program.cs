using System.IO;
using EasyInput.Clipboard.Core;
using EasyInput.Clipboard.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        if (!OperatingSystem.IsWindows()) { Console.Error.WriteLine("Windows native tests require Windows."); return 2; }
        if (args.Length > 1 && args[0] == "--target") return NativeTarget.Run(args[1]); if (args.Contains("--interactive")) { if (!args.Contains("--confirm-clipboard-use")) { Console.Error.WriteLine("Explicit --confirm-clipboard-use is required. These tests temporarily use the system clipboard."); return 2; } return NativeIntegration.Run(); }
        int ok = 0, fail = 0; void A(bool b) { if (!b) throw new Exception("assertion failed"); }
        void Test(string name, Action body) { try { body(); ok++; Console.WriteLine("PASS " + name); } catch (Exception ex) { fail++; Console.WriteLine("FAIL " + name + ": " + ex.GetType().Name); } }
        var root = Path.Combine(Path.GetTempPath(), "EasyInputClipboard-native-" + Guid.NewGuid());
        try
        {
            Test("CurrentUser DPAPI roundtrip", () => { byte[] bytes = [1, 2, 3, 4, 5]; var encrypted = Dpapi.Protect(bytes); A(!encrypted.SequenceEqual(bytes) && Dpapi.Unprotect(encrypted).SequenceEqual(bytes)); });
            Test("corrupt DPAPI ciphertext refused", () => { try { Dpapi.Unprotect([0, 1, 2]); throw new Exception("accepted"); } catch (System.ComponentModel.Win32Exception) { } });
            Test("HID BOOLEAN declarations use one byte ABI", () => { var methods = typeof(HidTransport).GetMethods(System.Reflection.BindingFlags.Static | System.Reflection.BindingFlags.NonPublic).Where(m => m.Name.StartsWith("HidD_") && m.ReturnType == typeof(bool)).ToList(); A(methods.Count == 4 && methods.All(m => System.Reflection.CustomAttributeExtensions.GetCustomAttribute<System.Runtime.InteropServices.MarshalAsAttribute>(m.ReturnParameter)?.Value == System.Runtime.InteropServices.UnmanagedType.U1)); });
            var store = new LocalStore(root); store.LoadSettings(); var lib = store.LoadIdentities();
            Test("DPAPI stored settings roundtrip", () => { store.SaveSettings(StableSettings.Default()); A(new LocalStore(root).LoadSettings().Workbench.Steps.Count == 8); });
            Test("actual WPF decoder rejects fake image", () => { var p = Path.Combine(root, "bad.png"); File.WriteAllText(p, "not an image"); A(!LocalStore.ReadableImage(p)); });
            Test("image save imports only explicitly selected valid PNG", () => { var frame = BitmapSource.Create(1, 1, 96, 96, PixelFormats.Bgra32, null, new byte[] { 0, 0, 0, 255 }, 4); var png = new PngBitmapEncoder(); png.Frames.Add(BitmapFrame.Create(frame)); var source = Path.Combine(root, "public-test.png"); using (var f = File.Create(source)) png.Save(f); var saved = store.ImportReference(lib.Profiles[0], source); A(saved.ReferenceName != null && LocalStore.ReadableImage(store.ResolveReference(saved)!)); });
            Test("application own editor cannot become a paste destination", () => { var w = new System.Windows.Window { Content = new System.Windows.Controls.PasswordBox(), Width = 200, Height = 100, ShowInTaskbar = false }; try { w.Show(); w.Activate(); ((System.Windows.Controls.PasswordBox)w.Content).Focus(); A(PasteDestination.Capture() is null); } finally { w.Close(); } });
            Console.WriteLine($"{ok} passed, {fail} failed; interactive clipboard/HID/DPI tests still require ACCEPTANCE.md"); return fail == 0 ? 0 : 1;
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }
}
