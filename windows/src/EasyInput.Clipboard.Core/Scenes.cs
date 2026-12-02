namespace EasyInput.Clipboard.Core;

public enum SceneKind { Transient, Workbench, Fixed }
public sealed record Scene(string Id, string Name, SceneKind Kind, IReadOnlyDictionary<int, string> Slots);
public sealed class SceneSelector
{
    IReadOnlyList<Scene> scenes = []; string current = "transient-default"; int burst; long lastRotation = long.MinValue / 2, lastActivity;
    public string CurrentId => current; public bool Selecting { get; private set; }
    public IReadOnlyList<Scene> Scenes => scenes; public Scene Active => scenes.First(s => s.Id == current);
    public SceneSelector(IReadOnlyList<Scene> values) => Replace(values);
    public static void Validate(IReadOnlyList<Scene> values)
    {
        if (values.Count == 0 || values.Count > 9 || values.Count(s => s.Kind == SceneKind.Fixed) > 7 || values.Count(s => s.Kind == SceneKind.Transient) != 1 || values[0].Id != "transient-default" || values[0].Kind != SceneKind.Transient || values.Count(s => s.Kind == SceneKind.Workbench) > 1 || values.Select(s => s.Id).Distinct().Count() != values.Count) throw new ArgumentException("需要默认临时场景，固定场景最多 7 组，场景编号不能重复。");
        foreach (var s in values) if (string.IsNullOrWhiteSpace(s.Id) || string.IsNullOrWhiteSpace(s.Name) || TextRules.Length(s.Name) > 24 || s.Slots.Any(p => p.Key is < 1 or > 8 || TextRules.Length(p.Value) > 2000)) throw new ArgumentException("场景名称最多 24 字，每槽最多 2,000 字。");
    }
    public void Replace(IReadOnlyList<Scene> values) { Validate(values); scenes = values.Select(s => s with { Slots = new Dictionary<int, string>(s.Slots) }).ToArray(); if (!scenes.Any(s => s.Id == current)) Reset(); }
    public void Select(string id) { if (!scenes.Any(s => s.Id == id)) throw new ArgumentException("场景不存在。"); current = id; Selecting = false; burst = 0; }
    public void Reset() { current = scenes[0].Id; Selecting = false; burst = 0; lastRotation = long.MinValue / 2; }
    public void Begin(long nowMs) { Selecting = true; burst = 0; lastActivity = nowMs; lastRotation = long.MinValue / 2; }
    public void Rotate(int delta, long nowMs) { if (!Selecting || delta == 0) return; var direction = Math.Sign(delta); lastActivity = nowMs; var ignored = burst == direction && nowMs - lastRotation < 250; lastRotation = nowMs; if (ignored) return; burst = direction; var index = scenes.ToList().FindIndex(s => s.Id == current); current = scenes[(index + direction + scenes.Count) % scenes.Count].Id; }
    public string Confirm() { Selecting = false; burst = 0; return current; }
    public bool Tick(long nowMs) { if (!Selecting || nowMs - lastActivity < 5000) return false; Confirm(); return true; }
}
public static class SceneTemplates
{
    public static List<Scene> Default() => [new("transient-default", "默认临时剪贴板", SceneKind.Transient, new Dictionary<int, string>()), new("system-content-workbench", "内容创作工作台", SceneKind.Workbench, new Dictionary<int, string>())];
    public static Scene Create(string name)
    {
        string[] texts = name switch
        {
            "常用短语" => ["收到，我马上处理。", "谢谢！", "我已阅读，稍后回复你。", "方便补充更多信息吗？", "我们可以约个时间继续聊。", "这个方案我同意。", "我需要再确认一下。", "辛苦了！"],
            "填写信息" => ["姓名：", "电话：", "邮箱：", "地址：", "公司：", "职位：", "日期：", "备注："],
            "会议协作" => ["我已记录这个事项。", "这个问题需要进一步确认。", "我建议先做一个小范围验证。", "我会在今天内同步进展。", "请把相关资料发给我。", "这个结论我认可。", "我们先把下一步拆小。", "会议纪要我来整理。"],
            _ => throw new ArgumentException("未知场景模板。")
        };
        return new(Guid.NewGuid().ToString(), name, SceneKind.Fixed, texts.Select((t, i) => (t, i)).ToDictionary(p => p.i + 1, p => p.t));
    }
}
