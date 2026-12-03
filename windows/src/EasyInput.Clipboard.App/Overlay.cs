using System.Runtime.InteropServices;
using System.Windows.Interop;
using System.Windows.Input;
using System.Windows.Media.Animation;
namespace EasyInput.Clipboard.App;

internal sealed class Overlay : Window
{
    readonly Controller owner; readonly TextBlock title = Ui.Label("EasyInput", 19), status = Ui.Label("", 12), scene = Ui.Label("", 14); readonly UniformGridEx board = new(); readonly Dictionary<int, Button> cards = new(); string? renderedScene; readonly WrapPanel receipt = new(); TaskCompletionSource<bool>? receiptAnswer;
    public nint Handle => new WindowInteropHelper(this).Handle;
    public Overlay(Controller controller)
    {
        owner = controller; Title = "EasyInput 剪贴板"; Width = 860; Height = 360; MinWidth = 780; MinHeight = 330; ShowInTaskbar = false; ShowActivated = false; Topmost = true; WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.CanResizeWithGrip; Background = Ui.Paper; FontFamily = new FontFamily("Microsoft YaHei UI");
        var root = new DockPanel { Margin = new Thickness(14) }; var header = new DockPanel(); DockPanel.SetDock(header, Dock.Top); header.Children.Add(title); var menu = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right }; DockPanel.SetDock(menu, Dock.Right); foreach (var (name, action) in new (string, Action)[] { ("场景", owner.EditScenes), ("工作台", owner.EditWorkbench), ("任务", owner.EditTask), ("配图", owner.EditVisuals), ("身份", owner.EditIdentities), ("设备", owner.ShowDevices), ("退出模式", () => _ = owner.ExitMode()) }) menu.Children.Add(Ui.Button(name, action)); header.Children.Add(menu); root.Children.Add(header);
        receipt.Visibility = Visibility.Collapsed; receipt.Children.Add(Ui.Button("已收到 · 确认并恢复", () => AnswerReceipt(true))); receipt.Children.Add(Ui.Button("未收到 · 保留槽并恢复", () => AnswerReceipt(false))); DockPanel.SetDock(receipt, Dock.Bottom); root.Children.Add(receipt); DockPanel.SetDock(status, Dock.Bottom); root.Children.Add(status); var left = new StackPanel { Width = 150, Margin = new Thickness(0, 8, 14, 4) }; DockPanel.SetDock(left, Dock.Left); left.Children.Add(Ui.Label("◉", 46)); left.Children.Add(scene); left.Children.Add(Ui.Button("选择场景", owner.SelectScene)); left.Children.Add(Ui.Label("按旋钮选场景\n转动预览 · 再按确认\n5 秒无操作自动确认", 11)); left.Children.Add(Ui.Button("隐藏到托盘", owner.HideBoard)); if (owner.Demo) { left.Children.Add(Ui.Button("演示切换模式", owner.DemoMode)); left.Children.Add(Ui.Button("演示下一场景", owner.DemoScene)); }
        root.Children.Add(left);
        for (int i = 0; i < InteractionPolicy.CardOrder.Count; i++) { int slot = InteractionPolicy.CardOrder[i]; var b = Ui.Button("", () => _ = owner.Slot(slot)); b.HorizontalContentAlignment = HorizontalAlignment.Stretch; b.VerticalContentAlignment = VerticalAlignment.Stretch; b.Background = SystemParameters.HighContrast ? SystemColors.ControlBrush : Brushes.White; b.Foreground = Ui.Ink; b.BorderBrush = new SolidColorBrush(Color.FromRgb(218, 226, 218)); b.Margin = new Thickness(4); b.PreviewMouseRightButtonUp += (_, e) => { e.Handled = true; owner.ClearSlot(slot); }; cards[slot] = b; board.Children.Add(b); }
        root.Children.Add(board); Content = root;
        SourceInitialized += (_, _) => { var h = Handle; SetWindowLongPtr(h, -20, GetWindowLongPtr(h, -20) | 0x08000000 | 0x80); LoadBounds(); };
        PreviewMouseLeftButtonDown += (_, e) => { if (e.OriginalSource is TextBlock && e.GetPosition(this).Y < 42) try { DragMove(); } catch { } };
        Closing += (_, e) => { if (!owner.Closing) { e.Cancel = true; _ = owner.ExitMode(); } else SaveBounds(); }; LocationChanged += (_, _) => ClampIfLost();
    }
    public void Render()
    {
        var s = owner.Session; if (renderedScene != s.ActiveSceneId) { renderedScene = s.ActiveSceneId; scene.Foreground = SystemParameters.HighContrast ? SystemColors.HighlightBrush : s.Selector.Active.Kind == SceneKind.Workbench ? Ui.Accent : Ui.Ink; if (SystemParameters.ClientAreaAnimation && !SystemParameters.HighContrast) { var slide = new TranslateTransform(); board.RenderTransform = slide; slide.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(16, 0, TimeSpan.FromMilliseconds(140))); } }
        title.Text = owner.Demo ? "EasyInput · 演示" : "EasyInput"; scene.Text = s.Selector.Active.Name + (s.Selector.Selecting ? "\n正在预览…" : ""); status.Text = owner.Status;
        foreach (var (i, b) in cards)
        {
            string heading = "", body = ""; switch (s.Selector.Active.Kind) { case SceneKind.Transient: var data = s.Slots.Get(i); heading = data is null ? "空槽 · 复制选区" : "已存 · 粘贴并确认"; body = data is null ? "保留当前输入焦点，按硬件存取" : Ui.Short(data.Preview); break; case SceneKind.Fixed: heading = "固定文本"; body = s.Selector.Active.Slots.GetValueOrDefault(i) ?? "未配置"; break; case SceneKind.Workbench: var step = owner.Settings.Workbench.Steps.Single(x => x.Slot == i); heading = step.Title; body = i == 5 && owner.Task.Visuals.IllustrationsOnly ? "本次仅配图 · 需确认身份" : Ui.Short(step.Prompt, 64); break; }
            var p = new StackPanel(); p.Children.Add(Ui.Label($"S{i}  {heading}", 14)); p.Children.Add(Ui.Label(body, 11)); b.Content = p; b.IsEnabled = s.Enabled && !s.Selector.Selecting && !s.PendingExit;
        }
    }
    public Task<bool> AskReceipt() { if (receiptAnswer is not null) throw new InvalidOperationException("上一笔粘贴仍待确认。"); receiptAnswer = new(TaskCreationOptions.RunContinuationsAsynchronously); receipt.Visibility = Visibility.Visible; return receiptAnswer.Task; }
    public void CancelReceipt() => AnswerReceipt(false);
    void AnswerReceipt(bool received) { var answer = receiptAnswer; if (answer is null) return; receiptAnswer = null; receipt.Visibility = Visibility.Collapsed; answer.TrySetResult(received); }
    void ClampIfLost() { if (!IsLoaded) return; var area = SystemParameters.WorkArea; if (Left + Width < area.Left + 40 || Left > SystemParameters.VirtualScreenLeft + SystemParameters.VirtualScreenWidth - 40 || Top + Height < area.Top + 40 || Top > SystemParameters.VirtualScreenTop + SystemParameters.VirtualScreenHeight - 40) { Left = area.Left + 30; Top = area.Top + 30; } }
    void LoadBounds() { if (owner.Demo) return; try { var p = owner.WindowStatePath; if (!File.Exists(p)) return; var data = System.Text.Json.JsonSerializer.Deserialize<Dictionary<string, double>>(File.ReadAllBytes(p)); if (data is null) return; double Read(string key, double fallback) => data.TryGetValue(key, out var v) && double.IsFinite(v) ? v : fallback; Left = Read("Left", 30); Top = Read("Top", 60); Width = Math.Clamp(Read("Width", 860), 780, Math.Max(780, SystemParameters.WorkArea.Width)); Height = Math.Clamp(Read("Height", 360), 330, Math.Max(330, SystemParameters.WorkArea.Height)); ClampIfLost(); } catch { Left = 30; Top = 60; } }
    void SaveBounds() { if (owner.Demo) return; try { var p = owner.WindowStatePath; var bytes = System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string, double> { { "Left", Left }, { "Top", Top }, { "Width", Width }, { "Height", Height } }); var temp = p + "." + Guid.NewGuid().ToString("N") + ".tmp"; File.WriteAllBytes(temp, bytes); File.Move(temp, p, true); } catch { } }
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern nint GetWindowLongPtr(nint h, int index);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern nint SetWindowLongPtr(nint h, int index, nint value);
    sealed class UniformGridEx : System.Windows.Controls.Primitives.UniformGrid { public UniformGridEx() { Rows = 2; Columns = 4; } }
}
