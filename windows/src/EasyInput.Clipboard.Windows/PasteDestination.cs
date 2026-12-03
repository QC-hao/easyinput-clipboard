using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Automation;
using Microsoft.Win32.SafeHandles;
using EasyInput.Clipboard.Core;
namespace EasyInput.Clipboard.Windows;

public sealed class PasteDestination : IProcessDestination
{
    readonly Func<bool>? operationValid; readonly nint window, focus; readonly long started, focusStarted; readonly int focusPid; readonly bool forCopy; readonly AutomationElement? element; readonly int[]? runtimeId; readonly int uiaPid; readonly long uiaStarted;
    public bool OperationValid => operationValid?.Invoke() ?? true; public int ProcessId { get; }
    public static string LastFailure { get; private set; } = "";
    PasteDestination(nint window, int pid, nint focus, int focusPid, AutomationElement? element, bool forCopy, Func<bool>? valid) { this.window = window; ProcessId = pid; this.focus = focus; this.focusPid = focusPid; this.element = element; this.forCopy = forCopy; operationValid = valid; started = Started(pid); focusStarted = Started(focusPid); if (element is not null) { runtimeId = element.GetRuntimeId(); uiaPid = element.Current.ProcessId; uiaStarted = Started(uiaPid); } }
    static long Started(int pid) => Process.GetProcessById(pid).StartTime.ToUniversalTime().Ticks;
    static nint FocusWindow() { var info = new GuiInfo { Size = Marshal.SizeOf<GuiInfo>() }; return GetGUIThreadInfo(0, ref info) ? info.Focus : 0; }
    static string Class(nint hwnd) { var b = new StringBuilder(256); GetClassName(hwnd, b, b.Capacity); return b.ToString(); }
    static DestinationFacts Facts(nint focus, AutomationElement? e) { var cls = Class(focus); bool edit = cls.Equals("Edit", StringComparison.OrdinalIgnoreCase) || cls.StartsWith("RichEdit", StringComparison.OrdinalIgnoreCase) || cls.Equals("Scintilla", StringComparison.OrdinalIgnoreCase); long style = GetWindowLongPtr(focus, -16).ToInt64(); bool writable = false; try { if (e is not null && e.TryGetCurrentPattern(ValuePattern.Pattern, out var pattern) && pattern is ValuePattern value) writable = !value.Current.IsReadOnly; } catch { } return new(e is not null, e?.Current.IsPassword ?? false, e?.Current.IsEnabled ?? false, e?.Current.ControlType.ProgrammaticName.Replace("ControlType.", "") ?? "", edit, edit && (style & 0x800) != 0, edit && (style & 0x20) != 0, writable); }
    static bool Anchored(AutomationElement element, nint root) { try { var cursor = element; for (int depth = 0; depth < 48 && cursor is not null; depth++, cursor = TreeWalker.RawViewWalker.GetParent(cursor)) { var handle = new nint(cursor.Current.NativeWindowHandle); if (handle != 0 && (handle == root || GetAncestor(handle, 2) == root)) return true; } } catch { } return false; }
    public static PasteDestination? Capture(Func<bool>? operationValid = null, bool forCopy = false)
    {
        LastFailure = ""; try
        {
            var w = GetForegroundWindow(); GetWindowThreadProcessId(w, out var pid); if (w == 0 || pid == 0 || pid == Environment.ProcessId) { LastFailure = "请先在目标应用中选中文字或放置光标。"; return null; }
            if (IsElevated((int)pid)) { LastFailure = "目标权限较高或无法读取进程身份，请使用普通权限窗口。"; return null; }
            var focus = FocusWindow(); if (focus == 0 || (focus != w && GetAncestor(focus, 2) != w)) { LastFailure = "目标正在切换焦点，请重试。"; return null; }
            GetWindowThreadProcessId(focus, out var focusPid); if (focusPid == 0 || IsElevated((int)focusPid)) { LastFailure = "无法安全确认目标输入进程。"; return null; }
            AutomationElement? e = null; try { var candidate = AutomationElement.FocusedElement; if (candidate is not null && Anchored(candidate, w)) e = candidate; } catch { }
            if (!DestinationPolicy.CanUse(forCopy, Facts(focus, e))) { LastFailure = e?.Current.IsPassword == true ? "密码框不接管复制或粘贴。" : forCopy ? "无法确认选区所在控件。" : "无法确认目标控件，请先点入输入位置。"; return null; }
            return new(w, (int)pid, focus, (int)focusPid, e, forCopy, operationValid);
        }
        catch { LastFailure = "目标窗口暂时无法验证，请重新选择内容或点击输入位置。"; return null; }
    }
    public bool OwnsClipboard(int pid) { try { return pid == ProcessId && Started(pid) == started || pid == focusPid && Started(pid) == focusStarted || pid == uiaPid && Started(pid) == uiaStarted; } catch { return false; } }
    public bool IsStillValid()
    {
        try
        {
            GetWindowThreadProcessId(window, out var liveRootPid); GetWindowThreadProcessId(focus, out var liveFocusPid);
            if (liveRootPid != ProcessId || liveFocusPid != focusPid || GetForegroundWindow() != window || FocusWindow() != focus || Started(ProcessId) != started || Started(focusPid) != focusStarted || IsElevated(ProcessId)) return false;
            AutomationElement? current = null; if (runtimeId is not null) { current = AutomationElement.FocusedElement; if (current is null || !current.GetRuntimeId().SequenceEqual(runtimeId) || !Anchored(current, window)) return false; }
            return DestinationPolicy.CanUse(forCopy, Facts(focus, current));
        }
        catch { return false; }
    }
    public bool RestoreFocus() { if (!OperationValid) return false; try { GetWindowThreadProcessId(window, out var pid); if (pid != ProcessId || Started(ProcessId) != started || IsElevated(ProcessId) || !SetForegroundWindow(window)) return false; if (IsStillValid()) return true; element?.SetFocus(); return IsStillValid(); } catch { return false; } }
    static bool IsElevated(int pid) { using var process = OpenProcess(0x1000, false, pid); if (process.IsInvalid || !OpenProcessToken(process, 8, out var token)) return true; try { return !GetTokenInformation(token, 20, out var elevation, 4, out _) || elevation != 0; } finally { CloseHandle(token); } }
    [StructLayout(LayoutKind.Sequential)] struct GuiInfo { public int Size; public uint Flags; public nint Active, Focus, Capture, MenuOwner, MoveSize, Caret; public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);
    [DllImport("user32.dll", SetLastError = true)] static extern bool GetGUIThreadInfo(uint thread, ref GuiInfo info);
    [DllImport("user32.dll")] static extern nint GetAncestor(nint hwnd, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(nint hwnd, StringBuilder name, int count);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern nint GetWindowLongPtr(nint hwnd, int index);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(nint hwnd);
    [DllImport("kernel32.dll", SetLastError = true)] static extern SafeProcessHandle OpenProcess(uint access, bool inherit, int pid);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(SafeProcessHandle process, uint access, out nint token);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(nint token, int kind, out int data, int size, out int length);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(nint handle);
}
