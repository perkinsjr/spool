using Avalonia.Automation;
using Avalonia.Controls.Shapes;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using Avalonia.Interactivity;

namespace Spool;

internal static partial class Ui
{
    public static SolidColorBrush Brush(string color) => new(Color.Parse(color));
    public const string CanvasColor = "#0B0C10";
    public static readonly IBrush Bg = Brush(CanvasColor), Side = Brush("#111217"), Tile = Brush("#181A20"),
        Raised = Brush("#24262E"), Rim = Brush("#292B33"), Ink = Brush("#FAFAFC"), Soft = Brush("#C4C6D0"),
        Dim = Brush("#9B9EAC"), Accent = Brush("#FF794B"), Dark = Brush("#1A0C05"), Good = Brush("#69DDB0"),
        Bad = Brush("#FF9387"), Gold = Brush("#FFCA66"), Hairline = Brush("#20FFFFFF");
    public static TextBlock Display(string text,double size,int lines = 1)
    {
        var title = Txt(text,size,Ink,Bold,lines > 1,lines);
        title.LetterSpacing = -size * .035;
        return title;
    }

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
        var value = Txt(text.ToUpperInvariant(),10,color ?? Dim,SemiBold);
        value.LetterSpacing = 1.6;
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
    { Height=5, MinHeight=0, MinWidth=0, Minimum=0, Maximum=1, Value=value, Foreground=Accent, Background=Rim, CornerRadius=new CornerRadius(4) };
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
        Border BackCover(int side)
        {
            var cover=Box(new Border(),Raised,0,14,Hairline);
            cover.Width=58; cover.Height=73;
            cover.RenderTransform=new RotateTransform(15*side);
            return cover.Centered().MarginOf(side*26,4,-side*26,-4);
        }
        var front=Box(IconOf(icon,27,Accent).Centered(),Gradient((0,"#4B2F26"),(1,"#201B20")),0,16,Brush("#60FF794B"));
        front.Width=66; front.Height=82;
        front.BoxShadow=BoxShadows.Parse("0 8 19 0 #66000000");
        var illustration=Layers(BackCover(-1),BackCover(1),front.Centered()).MarginOf(0,8,0,16);
        var stack = Stack(12,illustration,Display(title,23).Centered(),description.Centered());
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
        var row = Row(5);
        for (int i=0;i<labels.Length;i++)
        {
            int value = i;
            var button = Btn(labels[i],() => choose(value),null, i == selected ? "selected" : "ghost",i == selected ? Dark : Soft);
            button.Padding = new Thickness(15,9);
            button.CornerRadius=new CornerRadius(22);
            row.Children.Add(button);
        }
        return row.StartAt();
    }
    public static TextBox FilterField(string prompt,string text)
    {
        var field = new TextBox { Text=text, Watermark=prompt, Width=195, Height=36, MaxLength=240,
            InnerLeftContent=IconOf("search",15,Dim).MarginOf(11,0,0,0) }.Named(prompt);
        var clear=Tool("close","Clear filter",() => { field.Text=""; field.Focus(); },"ghost",14,Dim);
        clear.IsVisible=text.Length>0;
        field.InnerRightContent=clear;
        field.TextChanged += (_,_) => clear.IsVisible=!string.IsNullOrEmpty(field.Text);
        return field;
    }
    public static ComboBox Options<T>(IEnumerable<T> choices, int index, Action<int> select, string name)
    {
        var box = new ComboBox { ItemsSource=choices.ToList(), SelectedIndex=index, MinWidth=115, MaxDropDownHeight=320 }.Named(name);
        box.SelectionChanged += (_,_) => { if (box.SelectedIndex >= 0) select(box.SelectedIndex); };
        return box;
    }
    public static LinearGradientBrush VerticalFade(params (double Stop,string Color)[] stops)
    {
        var brush = Gradient(stops);
        brush.EndPoint = new RelativePoint(0,1,RelativeUnit.Relative);
        return brush;
    }
    public static LinearGradientBrush Gradient(params (double Stop,string Color)[] stops)
    {
        var brush = new LinearGradientBrush { StartPoint=new RelativePoint(0,0,RelativeUnit.Relative),
            EndPoint=new RelativePoint(1,0,RelativeUnit.Relative) };
        foreach (var stop in stops) brush.GradientStops.Add(new GradientStop(Color.Parse(stop.Color),stop.Stop));
        return brush;
    }
}
