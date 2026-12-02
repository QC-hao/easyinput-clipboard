namespace EasyInput.Clipboard.Core;

public sealed record ClipboardFormat(uint Id, string Name, byte[] Data);
public sealed record ClipboardSnapshot(IReadOnlyList<ClipboardFormat> Formats, string Preview)
{
    public long ByteLength => Formats.Sum(f => (long)f.Data.Length);
    public ClipboardSnapshot CloneData() => new(Formats.Select(f => f with { Data = f.Data.ToArray() }).ToArray(), Preview);
}
public sealed class SlotStore
{
    public const long PerSlotLimit = 64L * 1024 * 1024, TotalLimit = 256L * 1024 * 1024;
    readonly Dictionary<int, ClipboardSnapshot> values = [];
    readonly long[] versions = new long[9]; public long Version(int slot) { ValidateSlot(slot); return versions[slot]; }
    static void ValidateSlot(int slot) { if (slot is < 1 or > 8) throw new ArgumentOutOfRangeException(nameof(slot)); }
    public void Put(int slot, ClipboardSnapshot data)
    {
        ValidateSlot(slot); ArgumentNullException.ThrowIfNull(data);
        if (data.Formats.Count == 0 || data.ByteLength == 0 || data.Formats.Count > 128 || data.ByteLength > PerSlotLimit) throw new ArgumentException("剪贴板内容为空或超出单槽 64 MiB 限制。");
        if (values.Where(p => p.Key != slot).Sum(p => p.Value.ByteLength) + data.ByteLength > TotalLimit) throw new ArgumentException("临时槽位总内容超出 256 MiB，请先使用或清空部分槽位。");
        var copy = data.CloneData(); values[slot] = copy; versions[slot]++;
    }
    public ClipboardSnapshot? Get(int slot) { ValidateSlot(slot); return values.GetValueOrDefault(slot)?.CloneData(); }
    public void Clear(int slot) { ValidateSlot(slot); values.Remove(slot); versions[slot]++; }
    public void ClearAll() { values.Clear(); for (int i = 1; i <= 8; i++) versions[i]++; }
    public bool Contains(int slot) => values.ContainsKey(slot);
}
