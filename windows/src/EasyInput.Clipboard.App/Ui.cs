namespace EasyInput.Clipboard.App;

internal static class Ui
{
    public static readonly Brush Ink = SystemParameters.HighContrast ? SystemColors.WindowTextBrush : new SolidColorBrush(Color.FromRgb(32, 42, 42)), Accent = SystemParameters.HighContrast ? SystemColors.HighlightBrush : new SolidColorBrush(Color.FromRgb(37, 105, 83)), Paper = SystemParameters.HighContrast ? SystemColors.WindowBrush : new SolidColorBrush(Color.FromRgb(246, 247, 242));
    public static TextBlock Label(string s, double size = 14) => new() { Text = s, FontSize = size, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 6, 0, 6), Foreground = Ink };
    public static Button Button(string label, Action action) { var b = new Button { Content = label, Padding = new Thickness(12, 7, 12, 7), Margin = new Thickness(3), MinHeight = 32 }; b.Click += (_, _) => { try { action(); } catch (Exception ex) { Error(ex); } }; return b; }
    static int errorVisible; static string lastError = ""; static long lastErrorAt;
    public static void Error(Exception ex) { var message = ex is ArgumentException or InvalidOperationException or NotSupportedException ? ex.Message : "操作未完成。请检查文件、权限或设备连接后重试；原槽位保留。"; if (Interlocked.CompareExchange(ref errorVisible, 1, 0) != 0) return; try { if (message == lastError && Environment.TickCount64 - lastErrorAt < 5000) return; lastError = message; lastErrorAt = Environment.TickCount64; MessageBox.Show(message, "EasyInput", MessageBoxButton.OK, MessageBoxImage.Warning); } finally { Interlocked.Exchange(ref errorVisible, 0); } }
    public static bool Yes(string text) => MessageBox.Show(text, "EasyInput", MessageBoxButton.YesNo, MessageBoxImage.Question) == MessageBoxResult.Yes;
    public static string Short(string text, int max = 110) => text.Length > max ? text[..max] + "…" : text;
}
internal sealed class FormWindow : Window
{
    public StackPanel Fields { get; } = new() { Margin = new Thickness(22) }; readonly StackPanel actions = new() { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(12) };
    public FormWindow(string title, double width = 670, double height = 680) { Title = title; Width = width; Height = height; MinWidth = 450; MinHeight = 300; WindowStartupLocation = WindowStartupLocation.CenterScreen; Background = Ui.Paper; FontFamily = new FontFamily("Microsoft YaHei UI"); FontSize = 14; var dock = new DockPanel(); DockPanel.SetDock(actions, Dock.Bottom); dock.Children.Add(actions); dock.Children.Add(new ScrollViewer { Content = Fields, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }); Content = dock; }
    public TextBox Text(string title, string value, int lines = 1) { Fields.Children.Add(Ui.Label(title)); var t = new TextBox { Text = value, AcceptsReturn = lines > 1, TextWrapping = lines > 1 ? TextWrapping.Wrap : TextWrapping.NoWrap, MinHeight = lines * 23 + 8, MaxHeight = lines > 1 ? 360 : 36, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(7) }; Fields.Children.Add(t); return t; }
    public CheckBox Check(string title, bool value) { var c = new CheckBox { Content = title, IsChecked = value, Margin = new Thickness(0, 9, 0, 9) }; Fields.Children.Add(c); return c; }
    public ComboBox Choice(string title, IEnumerable<string> labels, int index) { Fields.Children.Add(Ui.Label(title)); var c = new ComboBox { ItemsSource = labels.ToList(), SelectedIndex = index, MinHeight = 34, Margin = new Thickness(0, 0, 0, 6) }; Fields.Children.Add(c); return c; }
    public void Action(string title, Action action) => actions.Children.Add(Ui.Button(title, action));
    public void Save(Action action) { Action("取消", () => DialogResult = false); Action("保存", () => { action(); DialogResult = true; }); }
}
