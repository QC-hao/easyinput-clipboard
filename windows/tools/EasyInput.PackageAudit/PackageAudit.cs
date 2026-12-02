using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
namespace EasyInput.Packaging;

public static class PackageAudit
{
    public static void Verify(string directory, string manifest)
    {
        directory = Path.GetFullPath(directory); var allowed = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "EasyInputClipboard.exe", "EasyInputClipboard.dll", "EasyInput.Clipboard.Core.dll", "EasyInput.Clipboard.Windows.dll", "EasyInputClipboard.deps.json", "EasyInputClipboard.runtimeconfig.json", "LICENSE.txt", "ThirdPartyNotices.txt", "Microsoft.NETCore.LICENSE.txt", "Microsoft.NETCore.NOTICES.txt", "Microsoft.WindowsDesktop.LICENSE.txt", "EasyInput.LICENSE.txt" };
        var deps = Path.Combine(directory, "EasyInputClipboard.deps.json"); using var doc = JsonDocument.Parse(File.ReadAllBytes(deps));
        foreach (var target in doc.RootElement.GetProperty("targets").EnumerateObject()) foreach (var library in target.Value.EnumerateObject())
        {
            if (!library.Name.StartsWith("runtimepack.Microsoft.", StringComparison.OrdinalIgnoreCase) && !library.Name.StartsWith("runtimepack/Microsoft.", StringComparison.OrdinalIgnoreCase)) continue;
            foreach (var kind in new[] { "runtime", "native", "resources", "runtimeTargets" }) if (library.Value.TryGetProperty(kind, out var assets)) foreach (var asset in assets.EnumerateObject())
            {
                var normalized = asset.Name.Replace('\\', '/'); var name = normalized.Split('/').Last(); if (name == "_._") continue;
                if (asset.Value.TryGetProperty("locale", out var locale)) name = locale.GetString() + "/" + name;
                else if (kind == "resources") { var segments = normalized.Split('/'); if (segments.Length > 1) name = segments[^2] + "/" + name; }
                allowed.Add(name);
            }
        }
        if (!File.Exists(Path.Combine(directory, "EasyInputClipboard.exe"))) throw new InvalidDataException("Missing Windows executable.");
        var files = new List<object>(); foreach (var path in EnumerateSafe(directory))
        {
            var name = Path.GetRelativePath(directory, path).Replace('\\', '/'); if (!allowed.Contains(name) && !RuntimeSatellite(name, allowed)) throw new InvalidDataException("Unexpected package file: " + name);
            var bytes = File.ReadAllBytes(path); if (name.EndsWith(".json", StringComparison.OrdinalIgnoreCase))
            {
                var text = Encoding.UTF8.GetString(bytes); if (text.Contains("/Users/", StringComparison.OrdinalIgnoreCase) || text.Contains("C:\\\\Users\\\\", StringComparison.OrdinalIgnoreCase) || text.Contains("identities.json", StringComparison.OrdinalIgnoreCase) || text.Contains("settings.dat", StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("Private path or data in package configuration.");
            }
            files.Add(new { Path = name, Bytes = bytes.LongLength, Sha256 = Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant() });
        }
        File.WriteAllBytes(manifest, JsonSerializer.SerializeToUtf8Bytes(new { Schema = 1, Runtime = "win-x64", Files = files }, new JsonSerializerOptions { WriteIndented = true })); Console.WriteLine($"Package audit passed: {files.Count} files; manifest contains relative paths and hashes only.");
    }
    static bool RuntimeSatellite(string name, HashSet<string> allowed) { var pieces = name.Split('/'); if (pieces.Length != 2 || !pieces[1].EndsWith(".resources.dll", StringComparison.OrdinalIgnoreCase)) return false; try { if (System.Globalization.CultureInfo.GetCultureInfo(pieces[0]).Name != pieces[0]) return false; } catch (System.Globalization.CultureNotFoundException) { return false; } return allowed.Contains(pieces[1].Replace(".resources.dll", ".dll", StringComparison.OrdinalIgnoreCase)); }
    static IEnumerable<string> EnumerateSafe(string dir) { foreach (var path in Directory.EnumerateFileSystemEntries(dir)) { var a = File.GetAttributes(path); if ((a & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException("Links are not permitted in a release."); if ((a & FileAttributes.Directory) != 0) { foreach (var child in EnumerateSafe(path)) yield return child; } else yield return path; } }
}
