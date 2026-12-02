using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using EasyInput.Clipboard.Core;
namespace EasyInput.Clipboard.Windows;

public sealed class HidTransport : IHidTransport
{
    readonly object sync = new(); readonly HidConnectionPolicy policy = new(); CancellationTokenSource? lifetime, readerStop; Task? monitor; FileStream? stream; SafeFileHandle? feature;
    IReadOnlyList<HidDeviceInfo> devices = []; string? selected; bool disposed;
    public IReadOnlyList<HidDeviceInfo> Devices { get { lock (sync) return devices; } }
    public string? SelectedDeviceId { get { lock (sync) return selected; } }
    public long ConnectionEpoch { get { lock (sync) return policy.Epoch; } }
    public bool IsCurrent(long epoch) { lock (sync) return policy.Epoch == epoch; }
    public event Action<FirmwareEvent, long>? ConnectionEvent; public event Action<long>? ConnectionLost; public event Action<long>? ConnectionOpened;
    public event Action<FirmwareEvent>? EventReceived; public event Action? Disconnected; public event Action? DevicesChanged;
    public Task StartAsync(CancellationToken cancellationToken) { if (lifetime is not null) return Task.CompletedTask; lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken); monitor = Monitor(lifetime.Token); return Task.CompletedTask; }
    async Task Monitor(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var found = Enumerate(); bool changed;
                lock (sync) { changed = !devices.Select(x => x.Id).SequenceEqual(found.Select(x => x.Id)); devices = found; }
                if (changed) DevicesChanged?.Invoke();
                string? id; long observed; lock (sync) { id = selected; observed = policy.Epoch; }
                if (id is not null && !found.Any(x => x.Id == id)) { Disconnect(observed, id); }
                if (SelectedDeviceId is null && found.Count == 1) SelectDevice(found[0].Id);
            }
            catch { /* transient enumeration failure is retried; an unrelated connection is not torn down */ }
            try { await Task.Delay(1000, ct).ConfigureAwait(false); } catch (OperationCanceledException) { break; }
        }
    }
    public void SelectDevice(string id)
    {
        lock (sync)
        {
            if (disposed) throw new ObjectDisposedException(nameof(HidTransport)); if (!devices.Any(x => x.Id == id)) throw new InvalidOperationException("设备已断开。"); if (selected == id) return;
            Disconnect(); var read = Open(id, 0x80000000, 0x40000000); var write = Open(id, 0xC0000000, 0); if (read.IsInvalid || write.IsInvalid) { read.Dispose(); write.Dispose(); throw new IOException("设备打开失败，请关闭其他连接程序。"); }
            selected = id; policy.Select(id); feature = write; stream = new(read, FileAccess.Read, 64, true); readerStop = CancellationTokenSource.CreateLinkedTokenSource(lifetime?.Token ?? default); ConnectionOpened?.Invoke(policy.Epoch); _ = ReadLoop(stream, id, policy.Epoch, readerStop.Token);
        }
    }
    async Task ReadLoop(FileStream source, string id, long epoch, CancellationToken ct) { try { var bytes = new byte[64]; while (!ct.IsCancellationRequested) { var n = await source.ReadAsync(bytes, ct).ConfigureAwait(false); if (n == 0) break; lock (sync) { if (!policy.Accept(epoch, id)) return; if (HidProtocol.TryParse(bytes.AsSpan(0, n), out var e)) { ConnectionEvent?.Invoke(e!, epoch); EventReceived?.Invoke(e!); } } } } catch (OperationCanceledException) { } catch (IOException) { } catch (ObjectDisposedException) { } finally { Disconnect(epoch, id); } }
    void Disconnect(long? expected = null, string? id = null)
    {
        bool notify; long notification;
        lock (sync) { if (expected is { } epoch && !policy.TryDisconnect(epoch, id!)) return; notify = selected is not null; if (expected is null) policy.Select(null); notification = policy.Epoch; selected = null; readerStop?.Cancel(); stream?.Dispose(); feature?.Dispose(); stream = null; feature = null; readerStop?.Dispose(); readerStop = null; }
        if (notify) { ConnectionLost?.Invoke(notification); Disconnected?.Invoke(); }
    }
    public Task RequestExitAsync(uint requestId, CancellationToken ct)
    {
        SafeFileHandle handle; lock (sync) { handle = feature ?? throw new IOException("设备已断开。"); }
        return Task.Run(() => { ct.ThrowIfCancellationRequested(); if (!HidD_SetFeature(handle, HidProtocol.ExitReport(requestId), 64)) throw new IOException("固件未响应退出请求，请在设备长按 S7。"); }, ct);
    }
    public async ValueTask DisposeAsync() { disposed = true; lifetime?.Cancel(); Disconnect(); if (monitor is not null) await monitor; lifetime?.Dispose(); }
    static SafeFileHandle Open(string id, uint access, uint flags) => CreateFile(id, access, 3, 0, 3, flags, 0);
    static List<HidDeviceInfo> Enumerate()
    {
        HidD_GetHidGuid(out var guid); var set = SetupDiGetClassDevs(ref guid, 0, 0, 0x12); var result = new List<HidDeviceInfo>(); if (set == new nint(-1)) return result;
        try
        {
            for (uint i = 0; ; i++)
            {
                var info = new InterfaceData { Size = Marshal.SizeOf<InterfaceData>() }; if (!SetupDiEnumDeviceInterfaces(set, 0, ref guid, i, ref info)) break; SetupDiGetDeviceInterfaceDetail(set, ref info, 0, 0, out var needed, 0); if (needed == 0) continue; var detail = Marshal.AllocHGlobal((int)needed);
                try
                {
                    Marshal.WriteInt32(detail, IntPtr.Size == 8 ? 8 : 6); if (!SetupDiGetDeviceInterfaceDetail(set, ref info, detail, needed, out _, 0)) continue; var path = Marshal.PtrToStringUni(detail + 4); if (path is null) continue; using var h = Open(path, 0, 0); if (h.IsInvalid) continue; var attr = new Attributes { Size = Marshal.SizeOf<Attributes>() }; if (!HidD_GetAttributes(h, ref attr) || !HidD_GetPreparsedData(h, out var preparsed)) continue;
                    try { if (HidP_GetCaps(preparsed, out var caps) == 0x110000 && HidConnectionPolicy.Matches(attr.Vid, attr.Pid, caps.Page, caps.Usage)) result.Add(new(path, $"EasyInput · {result.Count + 1}")); } finally { HidD_FreePreparsedData(preparsed); }
                }
                finally { Marshal.FreeHGlobal(detail); }
            }
        }
        finally { SetupDiDestroyDeviceInfoList(set); }
        return result.OrderBy(x => x.Id, StringComparer.OrdinalIgnoreCase).ToList();
    }
    [StructLayout(LayoutKind.Sequential)] struct InterfaceData { public int Size; public Guid Class; public uint Flags; public nuint Reserved; }
    [StructLayout(LayoutKind.Sequential)] struct Attributes { public int Size; public ushort Vid, Pid, Version; }
    [StructLayout(LayoutKind.Sequential)] struct Caps { public ushort Usage, Page, InputLength, OutputLength, FeatureLength; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)] public ushort[] Reserved; public ushort Link, InputButtons, InputValues, InputData, OutputButtons, OutputValues, OutputData, FeatureButtons, FeatureValues, FeatureData; }
    [DllImport("hid.dll")] static extern void HidD_GetHidGuid(out Guid guid);
    [DllImport("hid.dll", SetLastError = true)][return: MarshalAs(UnmanagedType.U1)] static extern bool HidD_GetAttributes(SafeFileHandle h, ref Attributes a);
    [DllImport("hid.dll", SetLastError = true)][return: MarshalAs(UnmanagedType.U1)] static extern bool HidD_GetPreparsedData(SafeFileHandle h, out nint data);
    [DllImport("hid.dll", SetLastError = true)][return: MarshalAs(UnmanagedType.U1)] static extern bool HidD_FreePreparsedData(nint data);
    [DllImport("hid.dll")] static extern int HidP_GetCaps(nint data, out Caps caps);
    [DllImport("hid.dll", SetLastError = true)][return: MarshalAs(UnmanagedType.U1)] static extern bool HidD_SetFeature(SafeFileHandle h, byte[] report, int length);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern SafeFileHandle CreateFile(string path, uint access, uint share, nint security, uint disposition, uint flags, nint template);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern nint SetupDiGetClassDevs(ref Guid guid, nint enumerator, nint parent, uint flags);
    [DllImport("setupapi.dll")] static extern bool SetupDiEnumDeviceInterfaces(nint set, nint device, ref Guid guid, uint index, ref InterfaceData data);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode)] static extern bool SetupDiGetDeviceInterfaceDetail(nint set, ref InterfaceData data, nint detail, uint size, out uint required, nint device);
    [DllImport("setupapi.dll")] static extern bool SetupDiDestroyDeviceInfoList(nint set);
}
