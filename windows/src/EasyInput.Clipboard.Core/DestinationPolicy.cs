namespace EasyInput.Clipboard.Core;

public sealed record DestinationFacts(bool UiaKnown, bool UiaPassword, bool UiaEnabled, string Role, bool NativeEdit, bool NativeReadOnly, bool NativePassword, bool UiaWritable = false);
public static class DestinationPolicy { public static bool CanUse(bool forCopy, DestinationFacts f) { if (f.NativePassword || f.UiaKnown && f.UiaPassword) return false; if (f.UiaKnown && !f.UiaEnabled) return false; if (forCopy) return f.UiaKnown || f.NativeEdit; if (f.UiaKnown && f.UiaWritable) return true; if (f.NativeEdit && !f.NativeReadOnly) return true; return f.UiaKnown && f.Role is "Edit" or "Document" or "Pane" or "Custom" or "List" or "DataGrid" or "Tree"; } }
