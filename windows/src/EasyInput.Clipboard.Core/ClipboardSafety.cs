namespace EasyInput.Clipboard.Core;

public sealed record FormatDescriptor(uint Id, string Name);
public static class ClipboardFormatPolicy
{
    public static IReadOnlyList<uint> Enumerate(Func<uint, (uint Id, int Error)> next) { uint current = 0; var result = new List<uint>(); while (true) { var value = next(current); if (value.Id == 0) { if (value.Error != 0) throw new System.ComponentModel.Win32Exception(value.Error); return result; } if (result.Count >= 128) throw new NotSupportedException("剪贴板格式过多。"); current = value.Id; result.Add(current); } }
    public static int Group(string name) => name switch { "Text" or "OEMText" or "UnicodeText" or "Locale" or "Rich Text Format" or "HTML Format" => 1, "PNG" or "DIB" or "DIBV5" => 2, "FileDrop" => 3, _ => 0 };
    public static IReadOnlyList<uint> SnapshotIds(IReadOnlyList<FormatDescriptor> formats)
    {
        if (formats.Count > 128) throw new NotSupportedException("剪贴板格式过多。"); bool dib = formats.Any(x => x.Id is 8 or 17); int group = 0; var result = new List<uint>();
        foreach (var f in formats) { if (dib && f.Id is 2 or 9) continue; int next = Group(f.Name); if (next == 0 || group != 0 && next != group) throw new NotSupportedException("剪贴板含无法完整恢复的格式或混合内容，请先复制普通文本再重试。"); group = next; result.Add(f.Id); }
        return result;
    }
}
public static class ClipboardTransaction
{
    public static void Apply(Action publish, Action rollback) { try { publish(); } catch (Exception write) { try { rollback(); } catch (Exception recovery) { throw new AggregateException("剪贴板写入和回滚均未完成，原内容仍保留在内存，请重试恢复。", write, recovery); } throw; } }
}
public sealed class ClipboardWriteFailure(ClipboardSnapshot original, uint sequence, Exception cause) : InvalidOperationException("剪贴板回滚待重试，原内容仍保留在内存。", cause) { public ClipboardSnapshot Original { get; } = original.CloneData(); public uint Sequence { get; } = sequence; }
public sealed record KeyStroke(ushort Key, bool Up);
public static class InputDispatch
{
    public static bool Send(ushort key, Func<int, bool> down, Func<IReadOnlyList<KeyStroke>, uint> send)
    {
        if (new[] { 0x10, 0x11, 0x12, 0x5B, 0x5C }.Any(down)) return false;
        KeyStroke[] inputs = [new(0x11, false), new(key, false), new(key, true), new(0x11, true)]; var count = send(inputs); if (count == 4) return true;
        if (count > 0) { var cleanup = new List<KeyStroke>(); if (count >= 2) cleanup.Add(new(key, true)); cleanup.Add(new(0x11, true)); send(cleanup); }
        return false;
    }
}
public sealed record PreparedInstruction(string Text, InteractionTicket Ticket) { public bool TryCopy(ClipboardSession s, WorkbenchSession w, Action<string> copy, long connectionEpoch = 0) { if (!InteractionPolicy.IsCurrent(Ticket, s, w, connectionEpoch)) return false; copy(Text); return true; } }
