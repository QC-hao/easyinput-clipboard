using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Threading;
using EasyInput.Clipboard.Core;
namespace EasyInput.Clipboard.Windows;

public sealed class ClipboardService : IClipboardService
{
    readonly Dispatcher dispatcher; readonly ClipboardFlow flow; readonly NativeClipboard native;
    public ClipboardService(nint owner, Dispatcher dispatcher) { this.dispatcher = dispatcher; native = new(owner); flow = new(native); }
    public bool HasPendingRestore => flow.HasPendingRestore;
    public bool LastInputWasPartial => native.LastInputWasPartial;
    public void CopyTextManually(string text) { dispatcher.VerifyAccess(); flow.CopyManually(Text(text)); }
    public Task<ClipboardSnapshot> CaptureSelectionAsync(IPasteDestination d, CancellationToken ct) => dispatcher.InvokeAsync(() => flow.Capture((IProcessDestination)d, ct)).Task.Unwrap();
    public Task<PasteOutcome> PasteAsync(ClipboardSnapshot s, IPasteDestination d, CancellationToken ct) => dispatcher.InvokeAsync(() => flow.Paste(s, (IProcessDestination)d, ct)).Task.Unwrap();
    public void Restore() => dispatcher.Invoke(flow.Restore);
    public void KeepCurrent() => dispatcher.Invoke(flow.KeepCurrent);
    public static ClipboardSnapshot Text(string value) => new([new(13, "UnicodeText", Encoding.Unicode.GetBytes(value + "\0"))], value);
}
internal sealed class NativeClipboard(nint owner) : IClipboardNative
{
    public uint Sequence => GetClipboardSequenceNumber();
    public int OwnerProcessId { get { GetWindowThreadProcessId(GetClipboardOwner(), out var pid); return (int)pid; } }
    static string FormatName(uint f) { if (f < 0xC000) return f switch { 1 => "Text", 7 => "OEMText", 2 => "Bitmap", 9 => "Palette", 8 => "DIB", 13 => "UnicodeText", 15 => "FileDrop", 16 => "Locale", 17 => "DIBV5", _ => "Unsafe" }; var sb = new StringBuilder(256); GetClipboardFormatName(f, sb, sb.Capacity); return sb.ToString(); }
    public ClipboardSnapshot Read() { if (!OpenClipboard(owner)) throw new InvalidOperationException("剪贴板正被其他程序占用，请重试。"); try { return ReadLocked(); } finally { CloseClipboard(); } }
    ClipboardSnapshot ReadLocked()
    {
        var available = ClipboardFormatPolicy.Enumerate(previous => { Marshal.SetLastPInvokeError(0); var id = EnumClipboardFormats(previous); return (id, id == 0 ? Marshal.GetLastPInvokeError() : 0); }); var formats = available.Select(id => new FormatDescriptor(id, FormatName(id))).ToList();
        var ids = ClipboardFormatPolicy.SnapshotIds(formats); var result = new List<ClipboardFormat>(); long size = 0;
        foreach (var id in ids) { var handle = GetClipboardData(id); var length = GlobalSize(handle).ToUInt64(); if (handle == 0 || length == 0 || length > (ulong)SlotStore.PerSlotLimit || size + (long)length > SlotStore.PerSlotLimit) throw new NotSupportedException("剪贴板内容无法安全保存。"); var data = GlobalLock(handle); if (data == 0) throw new Win32Exception(); try { var bytes = new byte[(int)length]; Marshal.Copy(data, bytes, 0, bytes.Length); result.Add(new(id, formats.First(x => x.Id == id).Name, bytes)); size += bytes.Length; } finally { GlobalUnlock(handle); } }
        var unicode = result.FirstOrDefault(x => x.Id == 13); var text = unicode is null ? result.FirstOrDefault()?.Name ?? "空剪贴板" : Encoding.Unicode.GetString(unicode.Data).TrimEnd('\0'); return new(result, text.Length > 2000 ? text[..2000] : text);
    }
    public uint Write(ClipboardSnapshot value) { if (!WriteCore(value, null, out var sequence)) throw new InvalidOperationException(); return sequence; }
    public bool TryWrite(ClipboardSnapshot value, uint expected, out uint written) => WriteCore(value, expected, out written);
    bool WriteCore(ClipboardSnapshot value, uint? expected, out uint written)
    {
        written = Sequence; ClipboardFlow.Validate(value); if (!OpenClipboard(owner)) throw new InvalidOperationException("剪贴板正被占用；原内容保留，请重试恢复。");
        try
        {
            if (expected is { } sequence && Sequence != sequence) return false;
            var original = ReadLocked(); using var next = new Prepared(value); using var rollback = new Prepared(original);
            try { ClipboardTransaction.Apply(next.Publish, rollback.Publish); } catch (AggregateException ex) { throw new ClipboardWriteFailure(original, Sequence, ex); }
            written = Sequence; return true;
        }
        finally { CloseClipboard(); }
    }
    public bool TryRestore(ClipboardSnapshot original, uint expected, out uint written)
    {
        written = Sequence; ClipboardFlow.Validate(original); using var restore = new Prepared(original); if (!OpenClipboard(owner)) throw new InvalidOperationException("原剪贴板恢复待重试，请在设备设置中处理。");
        try { if (Sequence != expected) return false; try { restore.Publish(); } catch (Exception ex) { throw new ClipboardWriteFailure(original, Sequence, ex); } written = Sequence; return true; } finally { CloseClipboard(); }
    }
    sealed class Prepared : IDisposable
    {
        readonly List<(uint Id, nint Handle)> memory = [];
        public Prepared(ClipboardSnapshot value) { try { foreach (var f in value.Formats) { if (ClipboardFormatPolicy.Group(f.Name) == 0) throw new NotSupportedException("不支持此格式。"); var h = GlobalAlloc(0x42, (nuint)f.Data.Length); if (h == 0) throw new OutOfMemoryException(); memory.Add((f.Id, h)); var p = GlobalLock(h); if (p == 0) throw new Win32Exception(); try { Marshal.Copy(f.Data, 0, p, f.Data.Length); } finally { GlobalUnlock(h); } } } catch { Dispose(); throw; } }
        public void Publish() { if (!EmptyClipboard()) throw new Win32Exception(); for (int i = 0; i < memory.Count; i++) { var (id, h) = memory[i]; if (SetClipboardData(id, h) == 0) throw new Win32Exception(); memory[i] = (id, 0); } }
        public void Dispose() { foreach (var (_, h) in memory) if (h != 0) GlobalFree(h); memory.Clear(); }
    }
    public bool CopyMayHaveChanged { get; private set; }
    public bool LastInputWasPartial { get; private set; }
    public bool SendCopy(IProcessDestination d) { CopyMayHaveChanged = false; if (d is PasteDestination p && !p.OperationValid || !d.IsStillValid()) return false; var complete = Send(0x43, out var count); CopyMayHaveChanged = count >= 2; LastInputWasPartial = !complete && count > 0; return complete; }
    public bool SendPaste(IProcessDestination d) { if (d is PasteDestination p && !p.OperationValid || !d.IsStillValid()) return false; var complete = Send(0x56, out var count); LastInputWasPartial = !complete && count > 0; return complete || count >= 2; }
    // A partial Ctrl+V prefix may already be queued. Keep our data until explicit receipt,
    // rather than restoring an unrelated original clipboard before the target reads it.
    static bool Send(ushort key, out uint accepted) { uint firstCount = 0; bool first = true; var complete = InputDispatch.Send(key, k => (GetAsyncKeyState(k) & 0x8000) != 0, keys => { var inputs = keys.Select(k => new Input { Type = 1, Union = new() { Keyboard = new() { VirtualKey = k.Key, Flags = k.Up ? 2u : 0u } } }).ToArray(); var count = SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Input>()); if (first) { first = false; firstCount = count; } return count; }); accepted = firstCount; return complete; }
    [StructLayout(LayoutKind.Sequential)] struct Input { public uint Type; public InputUnion Union; }
    [StructLayout(LayoutKind.Explicit, Size = 32)] struct InputUnion { [FieldOffset(0)] public KeyboardInput Keyboard; }
    [StructLayout(LayoutKind.Sequential)] struct KeyboardInput { public ushort VirtualKey, ScanCode; public uint Flags, Time; public nuint ExtraInfo; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] internal static extern uint RegisterClipboardFormat(string name);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, Input[] input, int size);
    [DllImport("user32.dll")] static extern bool OpenClipboard(nint owner);
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll", SetLastError = true)] static extern uint EnumClipboardFormats(uint previous);
    [DllImport("user32.dll")] static extern nint GetClipboardData(uint format);
    [DllImport("user32.dll")] static extern nint SetClipboardData(uint format, nint data);
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll")] static extern nint GetClipboardOwner();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClipboardFormatName(uint format, StringBuilder buffer, int size);
    [DllImport("kernel32.dll")] static extern nint GlobalAlloc(uint flags, nuint bytes);
    [DllImport("kernel32.dll")] static extern nint GlobalFree(nint h);
    [DllImport("kernel32.dll")] static extern nint GlobalLock(nint h);
    [DllImport("kernel32.dll")] static extern bool GlobalUnlock(nint h);
    [DllImport("kernel32.dll")] static extern nuint GlobalSize(nint h);
}
