using System.Buffers.Binary;
namespace EasyInput.Clipboard.Core;

public sealed record FirmwareEvent(byte Type, byte Value, uint Sequence);
public static class HidProtocol
{
    public const ushort VendorId = 0x303A, ProductId = 0x1006, UsagePage = 0xFF00, Usage = 2;
    public static bool TryParse(ReadOnlySpan<byte> bytes, out FirmwareEvent? value)
    {
        value = null; if (bytes.Length > 0 && bytes[0] == 0x11) bytes = bytes[1..];
        if (bytes.Length < 10 || bytes[0] != 6 || bytes[1] != 0 || bytes[2] != 1 || bytes[3] != 6) return false;
        value = new(bytes[4], bytes[5], BinaryPrimitives.ReadUInt32LittleEndian(bytes[6..10])); return true;
    }
    public static byte[] ExitReport(uint requestId) { var b = new byte[64]; b[0] = 0x10; b[1] = 0x45; b[2] = 0x49; b[3] = 0x43; b[4] = 1; b[5] = 1; BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(6, 4), requestId); return b; }
}
