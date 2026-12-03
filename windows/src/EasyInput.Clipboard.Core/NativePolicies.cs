namespace EasyInput.Clipboard.Core;

public interface IProcessDestination : IPasteDestination { int ProcessId { get; } bool OwnsClipboard(int pid) => pid == ProcessId; }
public interface IClipboardNative
{
    uint Sequence { get; }
    int OwnerProcessId { get; }
    ClipboardSnapshot Read(); uint Write(ClipboardSnapshot value);
    bool TryWrite(ClipboardSnapshot value, uint expected, out uint written);
    bool TryRestore(ClipboardSnapshot original, uint expected, out uint written);
    bool CopyMayHaveChanged { get; }
    bool SendCopy(IProcessDestination target); bool SendPaste(IProcessDestination target);
}
public sealed class ClipboardFlow(IClipboardNative native)
{
    readonly SemaphoreSlim gate = new(1, 1);
    (ClipboardSnapshot Data, uint Sequence)? pending;
    public bool HasPendingRestore => pending is not null;
    public async Task<ClipboardSnapshot> Capture(IProcessDestination target, CancellationToken ct)
    {
        await gate.WaitAsync(ct); try
        {
            if (pending is not null) throw new InvalidOperationException("请先处理上一次剪贴板恢复。"); ct.ThrowIfCancellationRequested();
            if (!target.IsStillValid()) throw new InvalidOperationException("输入目标已改变。");
            var before = native.Sequence; var original = native.Read(); Validate(original); if (native.Sequence != before) throw new InvalidOperationException("剪贴板正在变化，请重试。");
            var complete = native.SendCopy(target); if (!complete && !native.CopyMayHaveChanged) throw new InvalidOperationException("未向输入目标发送复制。");
            uint copied = before;
            // Cancellation prevents publishing a slot; it must not skip bounded cleanup after Ctrl+C.
            for (int i = 0; i < 40; i++) { await Task.Delay(20); copied = native.Sequence; if (copied != before) break; }
            if (copied == before) throw new InvalidOperationException("没有检测到目标复制的新内容。");
            if (!target.IsStillValid() || !target.OwnsClipboard(native.OwnerProcessId)) throw new InvalidOperationException("复制来源无法确认，请重试。");
            pending = (original, copied);
            try { if (!complete) throw new InvalidOperationException("复制按键未完整派发，原剪贴板已尝试恢复，请重试。"); var captured = native.Read(); Validate(captured); if (native.Sequence != copied || !target.OwnsClipboard(native.OwnerProcessId)) throw new InvalidOperationException("复制期间剪贴板再次变化，未保存。"); ct.ThrowIfCancellationRequested(); return captured.CloneData(); }
            finally { Restore(); }
        }
        finally { gate.Release(); }
    }
    public async Task<PasteOutcome> Paste(ClipboardSnapshot value, IProcessDestination target, CancellationToken ct)
    {
        await gate.WaitAsync(ct); try
        {
            if (pending is not null || !target.IsStillValid()) return PasteOutcome.Blocked;
            Validate(value); var before = native.Sequence; var original = native.Read(); Validate(original);
            if (!target.IsStillValid()) return PasteOutcome.Blocked;
            try { if (!native.TryWrite(value, before, out var written)) return PasteOutcome.Blocked; pending = (original, written); } catch (ClipboardWriteFailure failure) { pending = (failure.Original, failure.Sequence); throw; }
            if (!target.IsStillValid() || !native.SendPaste(target)) { Restore(); return PasteOutcome.Blocked; }
            // SendInput and clipboard reads cannot prove that the recipient inserted content.
            return PasteOutcome.NeedsConfirmation;
        }
        finally { gate.Release(); }
    }
    public void Restore() { if (pending is { } p) { try { native.TryRestore(p.Data, p.Sequence, out _); pending = null; } catch (ClipboardWriteFailure failure) { pending = (p.Data, failure.Sequence); throw; } } }
    public void CopyManually(ClipboardSnapshot value) { if (!gate.Wait(0)) throw new InvalidOperationException("剪贴板操作尚未完成。"); try { if (pending is not null) throw new InvalidOperationException("请先处理原剪贴板恢复。"); var seq = native.Sequence; Validate(native.Read()); try { if (!native.TryWrite(value, seq, out _)) throw new InvalidOperationException("剪贴板已变化，请重试。"); } catch (ClipboardWriteFailure failure) { pending = (failure.Original, failure.Sequence); throw; } } finally { gate.Release(); } }
    public void KeepCurrent() { pending = null; }
    public static void Validate(ClipboardSnapshot snapshot)
    {
        if (snapshot.Formats.Count > 128 || snapshot.ByteLength > SlotStore.PerSlotLimit) throw new InvalidOperationException("剪贴板内容超过安全上限。");
        if (snapshot.Formats.Any(f => f.Data.Length == 0)) throw new InvalidOperationException("剪贴板格式无法完整恢复。");
    }
}
public sealed class HidConnectionPolicy
{
    long epoch; public long Epoch => epoch;
    public bool TryDisconnect(long expected, string id) { if (!Accept(expected, id)) return false; Select(null); return true; }
    public string? Selected { get; private set; }
    public void Select(string? id) { Selected = id; epoch++; }
    public bool Accept(long callbackEpoch, string id) => Selected == id && epoch == callbackEpoch;
    public static bool Matches(ushort vid, ushort pid, ushort page, ushort usage) => vid == HidProtocol.VendorId && pid == HidProtocol.ProductId && page == HidProtocol.UsagePage && usage == HidProtocol.Usage;
}
