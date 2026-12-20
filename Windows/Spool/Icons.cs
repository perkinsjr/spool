using ShapePath = Avalonia.Controls.Shapes.Path;

namespace Spool;

internal static partial class Ui
{
    // Draw the sidebar mark and controls as vectors at the current Windows display scale.
    public static Control Logo()
    {
        Canvas c = new() { Width = 40, Height = 40 };
        foreach (var (color,path) in new[]
        {
            ("#FF6129","M4,21 V8 C4,2.2 8.5,0.2 13,3 L22,8.3 Z"),
            ("#FF8742","M4,24.2 L24.7,9.9 33.8,15.2 C38.5,18 38.5,22 33.8,24.8 L31.2,26.3 16,18.7 Z"),
            ("#FF4A1E","M4,27.5 L15.9,21.8 28.5,28 12.8,37 C8.2,39.6 4,37.2 4,32 Z")
        }) c.Children.Add(new ShapePath { Data = Geometry.Parse(path), Fill = Brush(color) });
        return new Viewbox { Width = 33, Height = 33, Child = c };
    }

    private static readonly Dictionary<string,string> Paths = new()
    {
        ["discover"]="M22,12 A10,10 0 1 1 2,12 A10,10 0 1 1 22,12 Z M16.5,7.5 L13.5,13.5 7.5,16.5 10.5,10.5 Z",
        ["movies"]="M3,9 H21 V19 Q21,21 19,21 H5 Q3,21 3,19 Z M3,9 L2,5 Q2,4 4,4 L18,1.5 Q20,1.3 20.5,3 L21,6 Z M7,4 L10,8 M13,2.5 L16,7",
        ["tv"]="M5,6 H19 Q22,6 22,9 V18 Q22,21 19,21 H5 Q2,21 2,18 V9 Q2,6 5,6 Z M8,2 L12,6 16,2",
        ["bookmark"]="M6,21 V5 Q6,3 8,3 H16 Q18,3 18,5 V21 L12,17 Z",
        ["saved"]="M6,21 V5 Q6,3 8,3 H16 Q18,3 18,5 V21 L12,17 Z",
        ["download"]="M12,3 V15 M7,10 L12,15 17,10 M3,15 V19 Q3,21 5,21 H19 Q21,21 21,19 V15",
        ["pc"]="M4,3 H20 Q22,3 22,5 V15 Q22,17 20,17 H4 Q2,17 2,15 V5 Q2,3 4,3 Z M12,17 V21 M8,21 H16",
        ["settings"]="M10,2 H14 L14.8,4.8 17,6 20,5.5 22,9 20,11 V13 L22,15 20,18.5 17,18 14.8,19.2 14,22 H10 L9.2,19.2 7,18 4,18.5 2,15 4,13 V11 L2,9 4,5.5 7,6 9.2,4.8 Z M16,12 A4,4 0 1 1 8,12 A4,4 0 1 1 16,12 Z",
        ["search"]="M18,10.5 A7.5,7.5 0 1 1 3,10.5 A7.5,7.5 0 1 1 18,10.5 Z M16,16 L21,21",
        ["plus"]="M5,12 H19 M12,5 V19",
        ["next"]="M9,5 L16,12 9,19", ["prev"]="M15,5 L8,12 15,19",
        ["left"]="M20,12 H4 L11,5 M4,12 L11,19",
        ["check"]="M4,12 L10,18 20,6",
        ["cloud"]="M7,19 H17 A5,5 0 1 0 16,9 A7,7 0 0 0 2,13 Q2,19 7,19 Z",
        ["box"]="M3,7 L12,2 21,7 V17 L12,22 3,17 Z M3,7 L12,12 21,7 M12,12 V22 M7.5,4.5 L16.5,9.5",
        ["refresh"]="M21,10 A9,9 0 1 0 20,17 M21,4 V10 H15",
        ["folder"]="M2,6 Q2,4 4,4 H9 L12,7 H20 Q22,7 22,9 V18 Q22,20 20,20 H4 Q2,20 2,18 Z M2,10 H22",
        ["close"]="M6,6 L18,18 M6,18 L18,6",
        ["trash"]="M3,6 H21 M9,6 V3 H15 V6 M5,6 L6,20 Q6,21 8,21 H16 Q18,21 18,20 L19,6 M10,10 V17 M14,10 V17",
        ["link"]="M10,14 L14,10 M13,16 L10,19 A4.3,4.3 0 1 1 5,13 L8,10 M11,8 L14,5 A4.3,4.3 0 1 1 20,11 L17,14",
        ["star"]="M12,2 L15,8.5 22,9 17,14 18,21 12,17.5 6,21 7,14 2,9 9,8.5 Z",
        ["play"]="M6,4 Q6,2 8,3 L21,11 Q22,12 21,13 L8,21 Q6,22 6,20 Z",
        ["pause"]="M6,4 H9 V20 H6 Z M15,4 H18 V20 H15 Z",
        ["volume"]="M3,9 H7 L12,5 V19 L7,15 H3 Z M16,8 Q20,12 16,16 M19,5 Q26,12 19,19",
        ["mute"]="M3,9 H7 L12,5 V19 L7,15 H3 Z M16,9 L22,15 M16,15 L22,9",
        ["tracks"]="M3,5 Q3,3 5,3 H19 Q21,3 21,5 V16 Q21,18 19,18 H10 L5,22 V18 Q3,18 3,16 Z M7,9 H17 M7,13 H12",
        ["full"]="M3,9 V3 H9 M15,3 H21 V9 M21,15 V21 H15 M9,21 H3 V15",
        ["exitfull"]="M3,9 H9 V3 M15,3 V9 H21 M21,15 H15 V21 M9,21 V15 H3",
        ["dots"]="M4,12 H4.1 M12,12 H12.1 M20,12 H20.1",
        ["rewind"]="M11,6 L3,12 11,18 Z M21,6 L13,12 21,18 Z",
        ["forward"]="M3,6 L11,12 3,18 Z M13,6 L21,12 13,18 Z",
        ["warning"]="M12,3 L22,20 H2 Z M12,9 V13 M12,16 V16.3",
        ["open"]="M14,3 H21 V10 M21,3 L11,13 M10,5 H5 Q3,5 3,7 V19 Q3,21 5,21 H17 Q19,21 19,19 V14",
        ["file"]="M5,2 H14 L20,8 V22 H5 Z M14,2 V8 H20 M9,12 H16 M9,16 H14",
        ["shield"]="M12,2 L21,6 V11 Q21,18 12,22 Q3,18 3,11 V6 Z M8,12 L11,15 16,9",
        ["info"]="M22,12 A10,10 0 1 1 2,12 A10,10 0 1 1 22,12 M12,11 V17 M12,7 V7.3",
        ["clock"]="M22,12 A10,10 0 1 1 2,12 A10,10 0 1 1 22,12 M12,6 V12 L16,15",
    };
    public static Control IconOf(string name, double size = 18, IBrush? color = null)
    {
        color ??= Ink;
        bool fill = name is "star" or "saved" or "play" or "pause" or "forward" or "rewind";
        var path = new ShapePath
        {
            Data = Geometry.Parse(Paths[name]), Stroke = color, Fill = fill ? color : null,
            StrokeThickness = name == "dots" ? 3.6 : 1.8, StrokeLineCap = PenLineCap.Round, StrokeJoin = PenLineJoin.Round
        };
        var area = new Canvas { Width = 24, Height = 24, Children = { path } };
        return new Viewbox { Width = size, Height = size, Child = area, VerticalAlignment = VerticalAlignment.Center };
    }
}
