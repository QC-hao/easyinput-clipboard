namespace EasyInput.Clipboard.Core;

public enum VisualMode { Undecided, Existing, Generated, None }
public sealed record VisualSkill(string Id, string Title);
public sealed record VisualWorkflow
{
    public VisualMode Mode { get; init; }
    public string SkillId { get; init; } = ""; public string Notes { get; init; } = "";
    public List<string> References { get; init; } = []; public List<string> Outputs { get; init; } = [];
    public bool PlanConfirmed { get; init; }
    public bool FilesConfirmedByUser { get; init; }
    public bool IllustrationsOnly { get; init; }
    public bool ArchiveTextOnly { get; init; }
    public static IReadOnlyList<VisualSkill> Catalog { get; } = new VisualSkill[] { new("ian-xiaohei-illustrations", "Ian 小黑 · 16:9 正文插图"), new("anthropic-art", "Anthropic Art · 概念插画"), new("gbro-cover-design", "gbro · 3:4 真人封面"), new("punk-cover", "Punk · 平台封面"), new("gc-minimal-zine-poster-v0-3", "Minimal Zine · 极简纸感海报"), new("photo-abstract-editorial", "Photo Abstract · 照片编辑海报"), new("scenes-gathered-zine-v1-3", "Gathered Scenes · 3:5 照片海报"), new("pixel-style-poster-skill", "Pixel Style · 印刷点阵海报") };
    public void Validate(Func<string, bool> readable)
    {
        if (!Enum.IsDefined(Mode) || TextRules.Length(Notes) > 4000 || References.Count > 20 || Outputs.Count > 20 || (References.Concat(Outputs)).Any(p => string.IsNullOrWhiteSpace(p) || p.Length > 4096)) throw new ArgumentException("配图要求最多 4,000 字，参考与产物各最多 20 张。");
        if (PlanConfirmed && (Mode == VisualMode.Undecided || (Mode == VisualMode.Generated && !Catalog.Any(s => s.Id == SkillId)) || References.Any(p => !readable(p)))) throw new ArgumentException("先选择可用配图方式、Skill 和参考图，再确认方案。");
        if (FilesConfirmedByUser && (Mode is VisualMode.None or VisualMode.Undecided || !PlanConfirmed || Outputs.Count == 0 || Outputs.Any(p => !readable(p)))) throw new ArgumentException("需先确认方案，添加并实际检查可读取的配图产物。");
        if (IllustrationsOnly && (Mode != VisualMode.Generated || !PlanConfirmed || !Catalog.Any(s => s.Id == SkillId))) throw new ArgumentException("S5 仅配图需要已确认的课堂 Skill 方案。");
    }
    public bool Complete(Func<string, bool> readable) => Mode == VisualMode.None || (Mode != VisualMode.Undecided && PlanConfirmed && FilesConfirmedByUser && Outputs.Count > 0 && Outputs.All(readable));
    public VisualWorkflow CloneData() => this with { References = [.. References], Outputs = [.. Outputs] };
    public VisualWorkflow ChangeDefinition(VisualMode mode, string skill, string notes, List<string> references)
    {
        if (Mode == mode && SkillId == skill && Notes == notes && References.SequenceEqual(references)) return CloneData();
        return this with { Mode = mode, SkillId = skill, Notes = notes, References = [.. references], PlanConfirmed = false, FilesConfirmedByUser = false, IllustrationsOnly = false, ArchiveTextOnly = false };
    }
    public string Status(Func<string, bool> readable) => Mode == VisualMode.None ? "本次无需图片" : Outputs.Any(p => !readable(p)) ? "配图文件缺失 · 需补齐" : Complete(readable) ? "用户已确认可用（非 Agent 验图）" : Outputs.Count > 0 ? "文件已添加 · 待检查" : PlanConfirmed ? "方案已确认 · 待准备图片" : "配图待规划";
    public string Describe() => $"配图方式：{Mode}\n选定 Skill：{SkillId}\n方案已确认：{PlanConfirmed}；人工可用确认：{FilesConfirmedByUser}（不代表 Agent 已看图）\nS5：{(IllustrationsOnly ? "仅配图" : "正文初稿")}\n缺图只归档文字：{ArchiveTextOnly}\n画面要求：{Notes}\n参考素材（不是成品）：\n{string.Join('\n', References)}\n配图产物（只记录路径，未上传）：\n{string.Join('\n', Outputs)}";
}
