namespace EasyInput.Clipboard.Core;

public sealed record InteractionTicket(long Generation, long Revision, string Scene, long ConnectionEpoch = 0);
public static class InteractionPolicy
{
    public static IReadOnlyList<int> CardOrder { get; } = Array.AsReadOnly(new[] { 8, 7, 6, 5, 4, 3, 2, 1 });
    public static InteractionTicket Ticket(ClipboardSession s, WorkbenchSession w, long connectionEpoch = 0) => new(s.Generation, w.Revision, s.ActiveSceneId, connectionEpoch);
    public static bool IsCurrent(InteractionTicket t, ClipboardSession s, WorkbenchSession w, long connectionEpoch = 0) => t.ConnectionEpoch == connectionEpoch && !s.PendingExit && !s.Selector.Selecting && t.Generation == s.Generation && t.Revision == w.Revision && t.Scene == s.ActiveSceneId;
    public static bool IsExitCurrent(int generation, ClipboardSession s) => s.PendingExit && s.Generation == generation;
    public static bool CanClear(PasteOutcome o, bool accepted) => o == PasteOutcome.Verified || accepted && o is PasteOutcome.NeedsConfirmation or PasteOutcome.Requested;
    public static string Compose(int slot, WorkbenchSession w, WorkbenchConfiguration c, bool confirmed, bool noFigure, Func<string, bool> readable)
    {
        var v = w.Visuals; v.Validate(readable);
        if (slot == 5 && v.IllustrationsOnly) { if (!confirmed) throw new InvalidOperationException("S5 仅配图需本次确认身份或不出镜。"); IdentityRules.ValidateFigure(w.Identity, v.SkillId, noFigure, w.Identity?.ReferenceName is not null && readable(w.Identity.ReferenceName)); }
        return w.BuildInstruction(slot, c, noFigure);
    }
}
