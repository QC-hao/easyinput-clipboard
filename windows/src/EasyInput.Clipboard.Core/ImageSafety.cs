namespace EasyInput.Clipboard.Core;

public static class ImageSafety { public static void Validate(long bytes, int width, int height, int frames) { if (bytes <= 0 || bytes > 32 * 1024 * 1024 || width <= 0 || height <= 0 || (long)width * height > 40_000_000 || frames != 1) throw new ArgumentException("请选择32MiB以内、4000万像素以内的单帧静态图片。"); } }
public sealed class LimitedImageStream(long limit = 32 * 1024 * 1024) : MemoryStream
{
    void Check(long count) { if (count < 0 || Position > limit - count) throw new ArgumentException("图片编码超过大小上限。"); }
    public override void Write(byte[] buffer, int offset, int count) { Check(count); base.Write(buffer, offset, count); }
    public override void Write(ReadOnlySpan<byte> buffer) { Check(buffer.Length); base.Write(buffer); }
    public override void WriteByte(byte value) { Check(1); base.WriteByte(value); }
    public override long Position { get => base.Position; set { if (value < 0 || value > limit) throw new ArgumentException("图片过大。"); base.Position = value; } }
    public override void SetLength(long value) { if (value < 0 || value > limit) throw new ArgumentException("图片过大。"); base.SetLength(value); }
    public override long Seek(long offset, SeekOrigin origin) { var next = origin switch { SeekOrigin.Begin => offset, SeekOrigin.Current => Position + offset, _ => Length + offset }; if (next < 0 || next > limit) throw new ArgumentException("图片过大。"); return base.Seek(offset, origin); }
}
