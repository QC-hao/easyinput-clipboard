namespace EasyInput.Clipboard.Core;

public enum PresentationEvent { Startup, ModeChanged, Reopen, Hide }
public sealed class AppPresentation { public bool Visible { get; private set; } public void Apply(PresentationEvent reason, bool enabled) { Visible = reason switch { PresentationEvent.Startup or PresentationEvent.Hide => false, PresentationEvent.ModeChanged or PresentationEvent.Reopen => enabled, _ => false }; } }
