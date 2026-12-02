using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Automation;
using EasyInput.Clipboard.Core;
namespace EasyInput.Clipboard.Windows;

public sealed class PasteDestination : IProcessDestination
{
    readonly Func<bool>? operationValid; public bool OperationValid => operationValid?.Invoke() ?? true;
    readonly nint window; readonly long started; readonly int[] runtimeId; readonly AutomationElement element;
    public int ProcessId { get; }
    PasteDestination(nint w, int pid, long start, AutomationElement e, Func<bool>? operationValid) { this.operationValid = operationValid; window = w; ProcessId = pid; started = start; element = e; runtimeId = e.GetRuntimeId(); }
    public static PasteDestination? Capture(Func<bool>? operationValid = null)
    {
        try
        {
            var w = GetForegroundWindow(); GetWindowThreadProcessId(w, out var pid);
            if (w == 0 || pid == Environment.ProcessId || IsElevated((int)pid)) return null;
            var e = AutomationElement.FocusedElement;
            if (e is null || e.Current.ProcessId != pid || !Editable(e)) return null;
            return new(w, (int)pid, Process.GetProcessById((int)pid).StartTime.ToUniversalTime().Ticks, e, operationValid);
        }
        catch { return null; }
    }
    static bool Editable(AutomationElement e) => !e.Current.IsPassword && e.Current.IsEnabled && e.Current.IsKeyboardFocusable && (e.Current.ControlType == ControlType.Edit || e.Current.ControlType == ControlType.Document || e.TryGetCurrentPattern(ValuePattern.Pattern, out _));
    public bool IsStillValid()
    {
        try
        {
            if (GetForegroundWindow() != window || IsElevated(ProcessId) || Process.GetProcessById(ProcessId).StartTime.ToUniversalTime().Ticks != started) return false;
            var current = AutomationElement.FocusedElement; return current is not null && Editable(current) && current.Current.ProcessId == ProcessId && current.GetRuntimeId().SequenceEqual(runtimeId);
        }
        catch { return false; }
    }
    public bool RestoreFocus()
    {
        if (!OperationValid) return false;
        try
        {
            GetWindowThreadProcessId(window, out var pid); if (pid != ProcessId || Process.GetProcessById(ProcessId).StartTime.ToUniversalTime().Ticks != started || IsElevated(ProcessId)) return false;
            if (!SetForegroundWindow(window)) return false; element.SetFocus(); return IsStillValid();
        }
        catch { return false; }
    }
    static bool IsElevated(int pid)
    {
        try
        {
            using var p = Process.GetProcessById(pid); if (!OpenProcessToken(p.Handle, 8, out var token)) return true;
            try { if (!GetTokenInformation(token, 20, out var elevation, 4, out _)) return true; return elevation != 0; } finally { CloseHandle(token); }
        }
        catch { return true; }
    }
    [DllImport("user32.dll")] static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(nint hwnd);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(nint process, uint access, out nint token);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(nint token, int kind, out int data, int size, out int length);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(nint h);
}
