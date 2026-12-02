using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Windows.Media.Imaging;
using EasyInput.Clipboard.Core;
namespace EasyInput.Clipboard.Windows;

public sealed class LocalStore : ILocalStore
{
    readonly StableFileStore store;
    public string Root { get; }
    public LocalStore(string? rootOverride = null) { Root = rootOverride ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "EasyInputClipboard"); store = new(Root, Dpapi.Protect, Dpapi.Unprotect); ProtectDirectory(Root); ProtectDirectory(Path.Combine(Root, "References")); }
    static void ProtectDirectory(string path) { var sid = WindowsIdentity.GetCurrent().User ?? throw new InvalidOperationException("无法确定当前用户。"); var acl = new DirectorySecurity(); acl.SetAccessRuleProtection(true, false); acl.AddAccessRule(new(sid, FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow)); new DirectoryInfo(path).SetAccessControl(acl); }
    public StableSettings LoadSettings() => store.LoadSettings(); public void SaveSettings(StableSettings s) => store.SaveSettings(s);
    public IdentityLibrary LoadIdentities() => store.LoadIdentities(); public void SaveIdentities(IdentityLibrary s) => store.SaveIdentities(s);
    public string? ResolveReference(Identity i) => store.ResolveReference(i);
    public Identity ImportReference(Identity i, string file) => store.ImportValidatedReference(i, ReadImage(file));
    public static bool ReadableImage(string file) { try { ReadImage(file); return true; } catch { return false; } }
    public static byte[] ReadImage(string file)
    {
        StableFileStore.CheckParents(Path.GetDirectoryName(Path.GetFullPath(file))!); if ((File.GetAttributes(file) & FileAttributes.ReparsePoint) != 0) throw new ArgumentException("图片不可为链接。");
        using var input = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read); if (input.Length == 0 || input.Length > 32 * 1024 * 1024) throw new ArgumentException("图片最多32 MiB。");
        // Lazy metadata inspection precedes decoding and encoding. Only one still frame is accepted.
        var decoder = BitmapDecoder.Create(input, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
        if (decoder.Frames.Count != 1) throw new ArgumentException("请选择单帧静态图片。"); var frame = decoder.Frames[0];
        if (frame.PixelWidth <= 0 || frame.PixelHeight <= 0 || (long)frame.PixelWidth * frame.PixelHeight > 40_000_000) throw new ArgumentException("图片像素过大，最多4000万像素。");
        ImageSafety.Validate(input.Length, frame.PixelWidth, frame.PixelHeight, decoder.Frames.Count); var encoder = new PngBitmapEncoder(); encoder.Frames.Add(BitmapFrame.Create(frame)); using var output = new LimitedImageStream(); encoder.Save(output); return output.ToArray();
    }

}
public static class Dpapi
{
    public static byte[] Protect(byte[] data) => Transform(data, true);
    public static byte[] Unprotect(byte[] data) => Transform(data, false);
    static byte[] Transform(byte[] data, bool protect) { var source = new Blob { Size = data.Length, Data = Marshal.AllocHGlobal(data.Length) }; Blob output = default; try { Marshal.Copy(data, 0, source.Data, data.Length); bool ok = protect ? CryptProtectData(ref source, null, 0, 0, 0, 1, out output) : CryptUnprotectData(ref source, 0, 0, 0, 0, 1, out output); if (!ok) throw new Win32Exception(); var bytes = new byte[output.Size]; Marshal.Copy(output.Data, bytes, 0, bytes.Length); return bytes; } finally { Marshal.FreeHGlobal(source.Data); if (output.Data != 0) LocalFree(output.Data); } }
    [StructLayout(LayoutKind.Sequential)] struct Blob { public int Size; public nint Data; }
    [DllImport("crypt32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CryptProtectData(ref Blob input, string? description, nint entropy, nint reserved, nint prompt, uint flags, out Blob output);
    [DllImport("crypt32.dll", SetLastError = true)] static extern bool CryptUnprotectData(ref Blob input, nint description, nint entropy, nint reserved, nint prompt, uint flags, out Blob output);
    [DllImport("kernel32.dll")] static extern nint LocalFree(nint memory);
}
