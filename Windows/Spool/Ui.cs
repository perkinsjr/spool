using Avalonia.Automation;
using Avalonia.Controls.Shapes;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using Avalonia.Interactivity;

namespace Spool;

internal static partial class Ui
{
    public static SolidColorBrush Brush(string color) => new(Color.Parse(color));
    public static readonly IBrush Bg = Brush("#0E0E11"), Side = Brush("#141417"), Tile = Brush("#1B1B20"),
        Raised = Brush("#25252B"), Rim = Brush("#2C2C32"), Ink = Brush("#F6F6F8"), Soft = Brush("#C8C8D0"),
        Dim = Brush("#A1A1AB"), Accent = Brush("#FF7744"), Dark = Brush("#170B06"), Good = Brush("#6CD9A6"),
        Bad = Brush("#FF9387"), Gold = Brush("#FFD071");

    public static TextBlock Txt(string text, double size = 14, IBrush? color = null, FontWeight weight = Normal,
        bool wrap = false, int lines = 1)
    {
        return new TextBlock
        {
            Text = text, FontSize = size, Foreground = color ?? Ink, FontWeight = weight,
            TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap, TextTrimming = TextTrimming.CharacterEllipsis,
            MaxLines = wrap ? lines == 1 ? 0 : lines : 1, VerticalAlignment = VerticalAlignment.Center
        };
    }
    public static TextBlock Copy(string text, IBrush? color = null, int lines = 0)
    {
        var block = Txt(text,14,color ?? Soft,Normal,true,lines);
        block.LineHeight = 21;
        return block;
    }
    public static TextBlock Eyebrow(string text, IBrush? color = null)
    {
        var value = Txt(text.ToUpperInvariant(),10.5,color ?? Dim,Bold);
        value.LetterSpacing = 1.4;
        return value;
    }
    public static StackPanel Stack(double spacing = 0, params Control[] children)
    {
        var stack = new StackPanel { Spacing = spacing };
        stack.Children.AddRange(children);
        return stack;
    }
    public static StackPanel Row(double spacing = 0, params Control[] children)
    {
        var row = Stack(spacing,children);
        row.Orientation = Orientation.Horizontal;
        row.VerticalAlignment = VerticalAlignment.Center;
        return row;
    }
    public static Grid Columns(string layout, double gap, params Control[] children)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions(layout), ColumnSpacing = gap };
        for (int i=0; i<children.Length; i++) { Grid.SetColumn(children[i],i); grid.Children.Add(children[i]); }
        return grid;
    }
    public static Grid Rows(string layout, double gap, params Control[] children)
    {
        var grid = new Grid { RowDefinitions = new RowDefinitions(layout), RowSpacing = gap };
        for (int i=0; i<children.Length; i++) { Grid.SetRow(children[i],i); grid.Children.Add(children[i]); }
        return grid;
    }
    public static Panel Layers(params Control[] children)
    {
        var panel = new Panel();
        panel.Children.AddRange(children);
        return panel;
    }
    public static Border Box(Control content, IBrush? color = null, double padding = 0, double corner = 0, IBrush? outline = null)
        => new() { Child = content, Padding = new Thickness(padding), CornerRadius = new CornerRadius(corner),
            Background = color, BorderBrush = outline, BorderThickness = new Thickness(outline == null ? 0 : 1) };

    public static T MarginOf<T>(this T control, double left, double top, double right, double bottom) where T:Control
    { control.Margin = new Thickness(left,top,right,bottom); return control; }
    public static T Align<T>(this T control, HorizontalAlignment h, VerticalAlignment v = VerticalAlignment.Center) where T:Control
    { control.HorizontalAlignment = h; control.VerticalAlignment = v; return control; }
    public static T StartAt<T>(this T control) where T:Control => control.Align(HorizontalAlignment.Left);
    public static T EndAt<T>(this T control) where T:Control => control.Align(HorizontalAlignment.Right);
    public static T Centered<T>(this T control) where T:Control => control.Align(HorizontalAlignment.Center);
    public static T Hint<T>(this T control, string? hint) where T:Control
    { if (!string.IsNullOrEmpty(hint)) ToolTip.SetTip(control,hint); return control; }
    public static T Named<T>(this T control, string name) where T:Control
    { AutomationProperties.SetName(control,name); return control; }

    public static Button Click(Control content, string description, Action action, string style = "flat")
    {
        var button = new Button { Content = content }.Named(description);
        if (style != "") button.Classes.Add(style);
        button.Click += (_,_) => action();
        return button;
    }
    public static Button Btn(string text, Action action, string? icon = null, string style = "", IBrush? tint = null, double size = 13)
    {
        var color = tint ?? (style == "primary" ? Dark : style == "chosen" ? Accent : Ink);
        Control content = Txt(text,size,color,SemiBold);
        if (icon != null) content = Row(8,IconOf(icon,16,color),content);
        return Click(content,text,action,style);
    }
    public static Button Tool(string icon, string label, Action action, string style = "ghost", double size = 18, IBrush? color = null)
        => Click(IconOf(icon,size,color ?? (style == "primary" ? Dark : Ink)),label,action,style).Hint(label);
    public static Border Chip(string text, IBrush? color = null, IBrush? background = null)
    {
        var badge = Box(Txt(text,11,color ?? Soft,SemiBold),background ?? Raised,0,5);
        badge.Padding = new Thickness(7,4);
        badge.VerticalAlignment = VerticalAlignment.Center;
        return badge;
    }
    public static ScrollViewer Scroll(Control content) => new()
    {
        Content = content, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        IsScrollChainingEnabled = false
    };
    public static ProgressBar Bar(double value = 0) => new()
    { Height=5, MinHeight=0, Minimum=0, Maximum=1, Value=value, Foreground=Accent, Background=Rim, CornerRadius=new CornerRadius(4) };
    public static ProgressBar Busy()
    {
        var bar = Bar();
        bar.IsIndeterminate = true;
        bar.Width = 110;
        bar.Height = 3;
        return bar;
    }
    public static Control Empty(string icon, string title, string body, Control? action = null)
    {
        var description = Copy(body,Dim);
        description.TextAlignment = TextAlignment.Center;
        description.MaxWidth = 425;
        var stack = Stack(12,Box(IconOf(icon,26,Accent),Brush("#30211E"),15,28).Centered(),
            Txt(title,19,Ink,SemiBold).Centered(),description.Centered());
        if (action != null) stack.Children.Add(action.Centered().MarginOf(0,6,0,0));
        return Box(stack.Centered(),null,28).MarginOf(0,24,0,24);
    }
    public static Control ErrorRow(string message, Action? retry = null)
    {
        var content = Columns("Auto,*,Auto",12,IconOf("warning",19,Bad),Copy(message,Soft),
            retry != null ? Btn("Retry",retry,"refresh") : new Border());
        return Box(content,Tile,16,10,Rim);
    }
    public static Control Tabs(string[] labels, int selected, Action<int> choose)
    {
        var row = Row(4);
        for (int i=0;i<labels.Length;i++)
        {
            int value = i;
            var button = Btn(labels[i],() => choose(value),null, i == selected ? "chosen" : "ghost",i == selected ? Accent : Soft);
            button.Padding = new Thickness(13,8);
            row.Children.Add(button);
        }
        return Box(row,Tile,4,11).StartAt();
    }
    public static ComboBox Options<T>(IEnumerable<T> choices, int index, Action<int> select, string name)
    {
        var box = new ComboBox { ItemsSource=choices.ToList(), SelectedIndex=index, MinWidth=115, MaxDropDownHeight=320 }.Named(name);
        box.SelectionChanged += (_,_) => { if (box.SelectedIndex >= 0) select(box.SelectedIndex); };
        return box;
    }
    public static LinearGradientBrush Gradient(params (double Stop,string Color)[] stops)
    {
        var brush = new LinearGradientBrush { StartPoint=new RelativePoint(0,0,RelativeUnit.Relative),
            EndPoint=new RelativePoint(1,0,RelativeUnit.Relative) };
        foreach (var stop in stops) brush.GradientStops.Add(new GradientStop(Color.Parse(stop.Color),stop.Stop));
        return brush;
    }
}
