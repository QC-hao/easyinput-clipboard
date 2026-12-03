using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;
namespace EasyInput.Clipboard.App;

internal sealed partial class Controller : IDisposable
{
    readonly Application app; readonly Overlay overlay; readonly LocalStore store; readonly HidTransport? hid; readonly ClipboardService? clipboard; readonly Forms.NotifyIcon tray; readonly DispatcherTimer timer; readonly CancellationTokenSource lifetime = new(); CancellationTokenSource operation = new();
    bool busy, disposed, quitRequested; readonly AppPresentation presentation = new(); Task? activeSlot; long uiEpoch = 0; uint demoSequence; readonly string? demoRoot;
    public string WindowStatePath { get { StableFileStore.CheckParents(store.Root); var p = Path.Combine(store.Root, "window.json"); if (File.Exists(p) && (File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0) throw new IOException(); return p; } }
    public bool Demo { get; }
    public bool Closing { get; private set; }
    public ClipboardSession Session { get; }
    public WorkbenchSession Task { get; } = new(); public StableSettings Settings { get; private set; }
    public IdentityLibrary Identities { get; private set; }
    public string Status { get; private set; } = "";
    public Controller(Application app, bool demo)
    {
        this.app = app; Demo = demo; demoRoot = demo ? Path.Combine(Path.GetTempPath(), "EasyInputClipboard-demo-" + Guid.NewGuid()) : null; store = new LocalStore(demoRoot); Settings = store.LoadSettings(); Identities = store.LoadIdentities(); Session = new(Settings.BuildScenes()); overlay = new(this); new WindowInteropHelper(overlay).EnsureHandle();
        if (!demo) { clipboard = new(overlay.Handle, app.Dispatcher); hid = new(); hid.ConnectionEvent += (e, epoch) => app.Dispatcher.BeginInvoke(() => { if (Closing || !hid.IsCurrent(epoch)) return; SyncConnection(epoch); Handle(e); }); hid.ConnectionOpened += epoch => app.Dispatcher.BeginInvoke(() => { if (!Closing && hid.IsCurrent(epoch)) SyncConnection(epoch); }); hid.ConnectionLost += epoch => app.Dispatcher.BeginInvoke(() => { if (Closing || !hid.IsCurrent(epoch)) return; SyncConnection(epoch); SetStatus("设备断开 · 临时内容已清除；重新连接后长按 S7 开启。"); }); hid.DevicesChanged += () => app.Dispatcher.BeginInvoke(() => { if (hid.Devices.Count > 1 && hid.SelectedDeviceId is null) SetStatus("发现多台设备，请在“设备”中选择。"); }); _ = hid.StartAsync(lifetime.Token); }
        tray = new() { Icon = System.Drawing.SystemIcons.Information, Text = demo ? "EasyInput 演示" : "EasyInput Clipboard", Visible = true }; var menu = new Forms.ContextMenuStrip(); void Add(string text, Action action) => menu.Items.Add(text, null, (_, _) => app.Dispatcher.BeginInvoke(action)); Add("显示八键板", Show); Add("固定场景", EditScenes); Add("内容工作台", EditWorkbench); Add("本次任务", EditTask); Add("配图", EditVisuals); Add("身份资料", EditIdentities); Add("设备与启动设置", ShowDevices); Add("退出程序", () => _ = Quit()); tray.ContextMenuStrip = menu; tray.DoubleClick += (_, _) => app.Dispatcher.BeginInvoke(Show);
        timer = new DispatcherTimer(TimeSpan.FromMilliseconds(200), DispatcherPriority.Background, (_, _) => { var actions = Session.Tick(Environment.TickCount64); if (actions.Count > 0) { CancelOperation(); Render(); } }, app.Dispatcher); timer.Start();
        SetStatus(demo ? "演示模式 · 不连接硬件、不发送粘贴、不读取正式资料。" : "就绪 · 连接 EasyInput，长按 S7 开启；设备模式之外不会接管按键。"); if (demo) DemoMode(); else ApplyPresentation(PresentationEvent.Startup);
    }
    void Render() { if (Closing) return; overlay.Render(); if (tray is not null) tray.Text = Session.Enabled ? "EasyInput · 剪贴板已开启" : "EasyInput · 待机，长按 S7 开启"; }
    void SetStatus(string value) { Status = value; Render(); }
    public bool BoardVisible => overlay.IsVisible;
    public void Show() => ApplyPresentation(PresentationEvent.Reopen);
    public void HideBoard() => ApplyPresentation(PresentationEvent.Hide);
    void ApplyPresentation(PresentationEvent reason) { if (Closing || quitRequested) return; presentation.Apply(reason, Session.Enabled); if (presentation.Visible) { overlay.WindowState = WindowState.Normal; overlay.Show(); } else overlay.Hide(); Render(); }
    void Handle(FirmwareEvent e) { foreach (var action in Session.Accept(e, Environment.TickCount64)) { switch (action.Kind) { case "slot": _ = Slot(action.Slot); break; case "mode-on": CancelOperation(); Task.Clear(); ApplyPresentation(PresentationEvent.ModeChanged); SetStatus("临时剪贴板已开启 · 空槽复制，已存槽粘贴后需确认。"); break; case "mode-off": case "exit-confirmed": CancelOperation(); Task.Clear(); SetStatus("设备已确认退出 · 临时内容已清空。"); ApplyPresentation(PresentationEvent.ModeChanged); break; case "scene-confirmed": CancelOperation(); SetStatus("当前场景：" + Session.Selector.Active.Name); break; default: Render(); break; } } }
    void CancelOperation() { operation.Cancel(); operation.Dispose(); operation = new(); Task.InvalidatePending(); }
    public void DemoMode() => Handle(new(1, Session.Enabled ? (byte)0 : (byte)1, ++demoSequence));
    public void DemoScene() { if (!Session.Enabled) DemoMode(); Handle(new(3, 1, ++demoSequence)); Handle(new(4, 1, ++demoSequence)); Handle(new(3, 1, ++demoSequence)); }
    InteractionTicket Ticket() => InteractionPolicy.Ticket(Session, Task, hid is null ? 0 : uiEpoch); bool IsCurrent(InteractionTicket ticket) => InteractionPolicy.IsCurrent(ticket, Session, Task, hid?.ConnectionEpoch ?? 0);
    void SyncConnection(long epoch) { if (uiEpoch == epoch) return; uiEpoch = epoch; CancelOperation(); Session.Disconnect(); Task.Clear(); Render(); }
    public void ClearSlot(int slot) { if (Session.Selector.Active.Kind != SceneKind.Transient) return; var ticket = Ticket(); var version = Session.Slots.Version(slot); if (Ui.Yes($"清空 S{slot} 的临时内容？") && IsCurrent(ticket) && Session.Slots.Version(slot) == version) { Session.Slots.Clear(slot); Render(); } }
    public Task Slot(int slot) { if (Closing || quitRequested) return System.Threading.Tasks.Task.CompletedTask; return activeSlot = PerformSlot(slot); }
    private async Task PerformSlot(int slot)
    {
        if (busy || !Session.Enabled || Session.PendingExit || Session.Selector.Selecting) return; busy = true;
        var ticket = Ticket(); var ct = operation.Token; var target = Demo ? null : PasteDestination.Capture(() => IsCurrent(ticket), Session.Selector.Active.Kind == SceneKind.Transient && !Session.Slots.Contains(slot));
        try
        {
            var scene = Session.Selector.Active;
            if (scene.Kind == SceneKind.Transient)
            {
                var data = Session.Slots.Get(slot);
                if (Demo) { if (data is null) Session.Slots.Put(slot, ClipboardService.Text($"S{slot} 演示内容 · 不访问系统剪贴板")); else Preview(data.Preview); Render(); return; }
                if (target is null) { SetStatus(PasteDestination.LastFailure + " 槽位内容保持不变。"); return; }
                if (data is null) { var captured = await clipboard!.CaptureSelectionAsync(target, ct); if (IsCurrent(ticket)) { Session.Slots.Put(slot, captured); SetStatus($"S{slot} 已保存 · 原剪贴板已恢复。"); } return; }
                await Paste(data, target, ticket, slot, ct); return;
            }
            string text;
            if (scene.Kind == SceneKind.Fixed) { text = scene.Slots.GetValueOrDefault(slot) ?? ""; if (text == "") { SetStatus("此键尚未配置固定文本。"); return; } }
            else
            {
                bool confirmed = false, noFigure = false;
                if (slot == 5 && Task.Visuals.IllustrationsOnly)
                {
                    if (!ConfirmFigure(ticket, out noFigure)) return;
                    confirmed = true; ticket = Ticket();
                }
                text = InteractionPolicy.Compose(slot, Task, Settings.Workbench, confirmed, noFigure, Readable);
                if (Task.Identity is { } identity) { var path = store.ResolveReference(identity); text += "\n\n本机身份参考图路径（未上传；Agent 未必可访问）：\n" + (path ?? "待补") + "\n请实际读取；WSL、远程或云端无法访问时，请我手动附加图片。"; }
            }
            if (!IsCurrent(ticket)) return;
            if (Demo || target is null) { Preview(text); return; }
            // Dialogs can take focus; only this original HWND, process lifetime and exact UIA element may be restored.
            if (!target.IsStillValid() && !target.RestoreFocus()) { Preview(text); return; }
            await Paste(ClipboardService.Text(text), target, ticket, 0, ct);
        }
        catch (OperationCanceledException) { SetStatus("模式或任务已变化，本次操作取消。"); }
        catch (Exception ex) { Ui.Error(ex); }
        finally { busy = false; Render(); }
    }
    bool Readable(string path) { try { if (!Path.IsPathFullyQualified(path)) { var i = Task.Identity; if (i is null || i.ReferenceName != path) return false; path = store.ResolveReference(i) ?? ""; } return LocalStore.ReadableImage(path); } catch { return false; } }
    async Task Paste(ClipboardSnapshot data, PasteDestination target, InteractionTicket ticket, int slot, CancellationToken ct)
    {
        if (!IsCurrent(ticket) || !target.IsStillValid()) return; var outcome = await clipboard!.PasteAsync(data, target, ct);
        if (outcome == PasteOutcome.Blocked) { SetStatus("粘贴未发送，槽位保留；请先处理原剪贴板恢复。"); return; }
        var version = slot == 0 ? 0 : Session.Slots.Version(slot);
        SetStatus((clipboard.LastInputWasPartial ? "按键派发不完整，请检查修饰键和目标。" : "已请求粘贴。") + "检查目标后在浮窗确认是否收到；不会自动回车。"); Show();
        bool accepted = await overlay.AskReceipt();
        try { clipboard.Restore(); } catch { SetStatus("原剪贴板恢复待重试；请到“设备”选择恢复或保留当前内容。原槽位保留。"); return; }
        if (slot != 0 && IsCurrent(ticket) && Session.Slots.Version(slot) == version && InteractionPolicy.CanClear(outcome, accepted)) Session.Slots.Clear(slot);
        SetStatus(accepted ? "已按人工确认处理；未自动发送回车。" : "尚未确认收到，原槽位保留。");
    }
    void Preview(string text)
    {
        var instruction = new PreparedInstruction(text, Ticket()); var w = new FormWindow(Demo ? "指令预览 · 演示不复制" : "指令预览 · 未发送", 760, 650); var t = w.Text("请核对指令；本程序不执行 Agent，也不自动发送回车。", text, 18); t.IsReadOnly = true;
        if (!Demo) w.Action("手动复制指令", () => { if (!instruction.TryCopy(Session, Task, clipboard!.CopyTextManually, hid?.ConnectionEpoch ?? 0)) throw new InvalidOperationException("模式、场景或任务已变化，旧指令失效，请重新准备。"); SetStatus("指令已手动复制；程序未执行或上传。"); }); w.Action("关闭", () => w.DialogResult = false); w.ShowDialog();
    }
    public void SelectScene() { if (!CanEdit() || !Session.Enabled || Session.PendingExit) return; var ticket = Ticket(); var w = new FormWindow("选择场景", 520, 420); var choices = Session.Selector.Scenes.ToList(); var c = w.Choice("屏幕选择与硬件旋钮共用同一组场景", choices.Select(x => x.Name), choices.FindIndex(x => x.Id == Session.ActiveSceneId)); w.Action("取消", () => w.DialogResult = false); w.Action("切换", () => { if (!IsCurrent(ticket)) throw new InvalidOperationException("模式或场景已变化，请重新选择。"); Session.SelectScene(choices[c.SelectedIndex].Id); CancelOperation(); SetStatus("当前场景：" + Session.Selector.Active.Name); w.DialogResult = true; }); w.ShowDialog(); }
    public async Task ExitMode()
    {
        if (!Session.Enabled) { overlay.Hide(); return; }
        if (Session.PendingExit) return; Session.BeginExit(); int generation = Session.Generation; CancelOperation(); Render(); var start = Environment.TickCount64;
        try
        {
            if (Demo) { Handle(new(1, 0, ++demoSequence)); return; }
            await hid!.RequestExitAsync((uint)Environment.TickCount, lifetime.Token).WaitAsync(TimeSpan.FromMilliseconds(1500), lifetime.Token);
            while (InteractionPolicy.IsExitCurrent(generation, Session) && Environment.TickCount64 - start < 1500) await System.Threading.Tasks.Task.Delay(25);
            if (InteractionPolicy.IsExitCurrent(generation, Session)) { Session.CancelExit(); SetStatus("未收到设备 mode-off 确认；请在设备长按 S7 退出。浮窗保留。"); }
        }
        catch { if (InteractionPolicy.IsExitCurrent(generation, Session)) { Session.CancelExit(); SetStatus("退出请求未确认；请长按 S7 退出，浮窗保留。"); } }
    }
    public async Task Quit(bool confirmed = false)
    {
        if (Closing || quitRequested) return; quitRequested = true;
        try
        {
            if (!confirmed && (Session.Enabled || busy || clipboard?.HasPendingRestore == true) && !Ui.Yes("退出程序会清空临时槽位和本次任务，已保存设置保留。\n未确认的粘贴会保留当前剪贴板，之前的内容将不再恢复。\n即使设备未确认退出，也关闭程序；如键盘仍在模式中，请长按 S7。\n\n确认退出？")) return;
            CancelOperation(); clipboard?.KeepCurrent(); overlay.CancelReceipt();
            if (activeSlot is { IsCompleted: false }) try { await activeSlot.WaitAsync(TimeSpan.FromMilliseconds(1000)); } catch (TimeoutException) { } catch (OperationCanceledException) { }
            if (Session.Enabled) await ExitMode();
            Closing = true; app.Shutdown();
        }
        finally { quitRequested = false; if (!Closing) ApplyPresentation(PresentationEvent.ModeChanged); }
    }
    public void Dispose() { if (disposed) return; disposed = true; Closing = true; timer.Stop(); lifetime.Cancel(); operation.Cancel(); tray.Visible = false; tray.Dispose(); if (hid is not null) { var cleanup = System.Threading.Tasks.Task.Run(async () => await hid.DisposeAsync()); try { cleanup.Wait(TimeSpan.FromSeconds(2)); } catch (AggregateException) { } } Session.Disconnect(); Task.Clear(); overlay.Close(); lifetime.Dispose(); operation.Dispose(); if (demoRoot is not null) try { Directory.Delete(demoRoot, true); } catch { } }
    void SaveSettings(StableSettings value) { value.Validate(); store.SaveSettings(value); Settings = value; Session.Selector.Replace(value.BuildScenes()); CancelOperation(); Render(); }
    bool CanEdit() { if (!busy) return true; SetStatus("请先完成或关闭当前操作窗口，再编辑设置。"); return false; }
}
