using System.Globalization;
namespace EasyInput.Clipboard.Core;

public static class TextRules { public static int Length(string value) => new StringInfo(value).LengthInTextElements; }
public sealed record Identity(Guid Id, string Name, string Kind, string Introduction, string Style, string? ReferenceName)
{
    public void Validate() { if (Id == Guid.Empty || string.IsNullOrWhiteSpace(Name) || TextRules.Length(Name) > 80 || Kind is not ("human" or "pet") || TextRules.Length(Introduction) > 2000 || TextRules.Length(Style) > 2000) throw new ArgumentException("身份名称为 1—80 字，介绍和风格各最多 2,000 字。"); if (ReferenceName is string n && (string.IsNullOrWhiteSpace(n) || n.Length >= 150 || n.Contains("..") || n.IndexOfAny(['/', '\\', ':', '\0']) >= 0)) throw new ArgumentException("参考图片必须是身份库内的文件名。"); }
}
public sealed record IdentityLibrary(int Version, List<Identity> Profiles) { public void Validate() { if (Version != 1 || Profiles.Count > 500 || Profiles.Select(p => p.Id).Distinct().Count() != Profiles.Count) throw new ArgumentException("身份库版本不支持或记录重复；原文件保留。"); foreach (var p in Profiles) p.Validate(); } }
public static class IdentityRules
{
    public static void ValidateFigure(Identity? identity, string skill, bool noFigure, bool referenceReadable) { if (skill != "gbro-cover-design") return; if (identity?.Kind != "human" || noFigure || !referenceReadable) throw new ArgumentException("gbro 需要真人出镜和有效人脸参考图，不接受宠物或不出镜。"); }
    public static IdentityLibrary Default() => new(1, [new(Guid.Parse("00000000-0000-4000-8000-000000000001"), "真人", "human", "", "", null), new(Guid.Parse("00000000-0000-4000-8000-000000000002"), "宠物动画", "pet", "", "", null)]);
}
