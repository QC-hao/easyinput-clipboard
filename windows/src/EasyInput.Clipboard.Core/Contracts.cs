namespace EasyInput.Clipboard.Core;

public enum PasteOutcome { Blocked, Requested, Verified, NeedsConfirmation }
public interface IPasteDestination { bool IsStillValid(); }
public interface IClipboardService
{
    Task<ClipboardSnapshot> CaptureSelectionAsync(IPasteDestination destination, CancellationToken cancellationToken);
    Task<PasteOutcome> PasteAsync(ClipboardSnapshot snapshot, IPasteDestination destination, CancellationToken cancellationToken);
}
public sealed record HidDeviceInfo(string Id, string Name);
public interface IHidTransport : IAsyncDisposable
{
    IReadOnlyList<HidDeviceInfo> Devices { get; }
    string? SelectedDeviceId { get; }
    event Action<FirmwareEvent>? EventReceived; event Action? Disconnected;
    Task StartAsync(CancellationToken cancellationToken); void SelectDevice(string id); Task RequestExitAsync(uint requestId, CancellationToken cancellationToken);
}
public interface ILocalStore
{
    StableSettings LoadSettings(); void SaveSettings(StableSettings settings);
    IdentityLibrary LoadIdentities(); void SaveIdentities(IdentityLibrary library);
    string? ResolveReference(Identity identity); Identity ImportReference(Identity identity, string file);
}
