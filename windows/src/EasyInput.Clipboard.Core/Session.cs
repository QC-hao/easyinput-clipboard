namespace EasyInput.Clipboard.Core;

public sealed record SessionAction(string Kind, int Slot = 0);
public sealed class ClipboardSession
{
    uint? lastSequence; public bool Enabled { get; private set; }
    public int Generation { get; private set; }
    public bool PendingExit { get; private set; }
    public SceneSelector Selector { get; }
    public SlotStore Slots { get; } = new(); public string ActiveSceneId => Selector.CurrentId;
    public ClipboardSession(IReadOnlyList<Scene> scenes) { Selector = new(scenes); }
    public IReadOnlyList<SessionAction> Accept(FirmwareEvent e, long nowMs)
    {
        if (lastSequence is uint last && unchecked((int)(e.Sequence - last)) <= 0) return [];
        lastSequence = e.Sequence;
        if (e.Type == 1) { if (e.Value > 1) return []; if (Enabled == (e.Value == 1)) return []; var pending = PendingExit; Enabled = e.Value == 1; Generation++; PendingExit = false; Selector.Reset(); Slots.ClearAll(); return [new(Enabled ? "mode-on" : pending ? "exit-confirmed" : "mode-off")]; }
        if (!Enabled || PendingExit) return [];
        if (e.Type == 2) { if (e.Value is < 1 or > 8 || Selector.Selecting) return []; return [new("slot", e.Value)]; }
        if (e.Type == 3) { if (Selector.Selecting) { Selector.Confirm(); Generation++; return [new("scene-confirmed")]; } Selector.Begin(nowMs); return [new("scene-selecting")]; }
        if (e.Type == 4 && Selector.Selecting) { Selector.Rotate(unchecked((sbyte)e.Value), nowMs); return [new("scene-preview")]; }
        return [];
    }
    public IReadOnlyList<SessionAction> Tick(long nowMs) { if (Enabled && Selector.Tick(nowMs)) { Generation++; return [new("scene-confirmed")]; } return []; }
    public void SelectScene(string id) { if (!Enabled || PendingExit) throw new InvalidOperationException("请先在设备开启剪贴板模式。"); Selector.Select(id); Generation++; }
    public void BeginExit() { if (Enabled) PendingExit = true; }
    public void CancelExit() => PendingExit = false;
    public void Disconnect() { Enabled = false; PendingExit = false; Generation++; Slots.ClearAll(); Selector.Reset(); lastSequence = null; }
}
