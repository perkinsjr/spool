namespace Spool;

internal sealed partial class MainWindow
{
    // Full-bleed art follows the content's arranged bounds. A decoded image must
    // never contribute its intrinsic height to the enclosing scroll view.
    private sealed class BackdropLayer : Panel
    {
        protected override Size MeasureOverride(Size availableSize)
        {
            base.MeasureOverride(availableSize);
            return default;
        }
    }

    private Control Backdrop(Film? film,bool detailPage = false,string? localName = null)
    {
        var image = art.Picture(film?.Background,0,true,fallback:localName);
        var scene = Columns(detailPage ? "27*,73*" : "15*,85*",0,new Border(),image);
        bool narrow = Usable < 840;
        var shadow = new Border { Background = Gradient((0,CanvasColor),(detailPage ? .27 : .15,CanvasColor),
            (detailPage ? .47 : .34,"#D90B0C10"),(detailPage ? .65 : .56,narrow ? "#AA0B0C10" : "#670B0C10"),
            (.87,detailPage && narrow ? "#8C0B0C10" : "#000B0C10")) };
        var vignette = new Border { Background = VerticalFade((0,"#E208090D"),(.10,"#9508090D"),(.28,"#0008090D"),(.54,"#000B0C10"),(.76,"#550B0C10"),(.94,"#EA0B0C10"),(1,CanvasColor)) };
        return new BackdropLayer { ClipToBounds=true, IsHitTestVisible=false, Children = { scene,shadow,vignette } };
    }
    private static Control SpotlightLabel()
    {
        var strokes = Row(3);
        for (int i=0; i<3; i++)
            strokes.Children.Add(new Border { Width=4,Height=13,CornerRadius=new CornerRadius(1.5),
                Background=Accent,Opacity=1-i*.25,RenderTransform=new SkewTransform(-21,0) });
        var label = Eyebrow("Spotlight",Accent);
        label.LetterSpacing = 2.15;
        label.FontSize = 11;
        return Row(11,strokes,label).MarginOf(2,0,0,0);
    }

    private Control Feature()
    {
        var features = browse.Spotlight;
        spotlight %= features.Length;
        var film = features[spotlight];
        void Move(int index) { spotlight = (index + features.Length) % features.Length; Redraw(); }
        bool compact = Usable < 770 || ClientSize.Height < 670;
        double size = Math.Clamp(Usable * .057,38,68);
        double maxWidth = Math.Min(680,Usable * .67);
        var label = Display(film.Name,Math.Min(size,Math.Max(size*.74,maxWidth / Math.Max(1,film.Name.Length*.53))),2);
        label.LineHeight = label.FontSize * 1.09;
        label.Hint(film.Name);
        var description = Copy(film.Overview,Brush("#D1D2DA"),compact ? 2 : 3);
        description.FontSize=compact ? 14 : 15;
        description.LineHeight=compact ? 21 : 23;
        description.MaxWidth=Math.Min(465,Usable * .60);
        description.HorizontalAlignment=HorizontalAlignment.Left;
        description.IsVisible=!string.IsNullOrWhiteSpace(film.Overview);
        var more = Btn("Find downloads",() => OpenFilm(film),"download","primary",size:14);
        more.Padding = new Thickness(19,10);
        var saved = BookmarkButton(film,!compact);
        saved.Height=more.Height=compact ? 42 : 46;
        if (compact) saved.Width=42;
        var text = Stack(compact ? 10 : 14,SpotlightLabel(),label,Metadata(film),description,
            Row(11,more,saved).MarginOf(0,compact ? 7 : 10,0,0));
        text.Width=maxWidth;
        text.Align(HorizontalAlignment.Left,VerticalAlignment.Bottom)
            .MarginOf(Gutter,ToolbarHeight + 18,0,compact ? 22 : 32);

        var dots = Row();
        for (int i=0;i<features.Length;i++)
        {
            int index=i;
            var dash = Box(new Border { Width=compact ? 13 : 21,Height=3 },i == spotlight ? Accent : Brush("#73FFFFFF"),0,2);
            var step=Box(dash,Brush("#00000000")); step.Padding=new Thickness(3,14);
            dots.Children.Add(Click(step,features[i].Name,() => Move(index)).Hint(features[i].Name));
        }
        Button Arrow(string icon,string name,int step)
        {
            var button=Tool(icon,name,() => Move(spotlight+step),"glass",17);
            button.CornerRadius=new CornerRadius(22); button.Padding=new Thickness(0);
            button.Width=button.Height=38;
            return button;
        }
        var control = Row(9,dots.MarginOf(0,0,8,0),Arrow("prev","Previous feature",-1),Arrow("next","Next feature",1));
        control.IsVisible = features.Length > 1;
        control.Align(HorizontalAlignment.Right,VerticalAlignment.Bottom).MarginOf(0,0,Gutter,compact ? 24 : 36);
        var scene=Box(Layers(Backdrop(film),text,control),Bg);
        scene.MinHeight=compact ? 358 : Math.Clamp(Usable*.44,417,520);
        scene.ClipToBounds=true;
        return scene.MarginOf(-Gutter,0,-Gutter,-12);
    }

    private static string TimeLeft(Movie movie)
    {
        if (movie.Duration <= 0) return Format.Time(movie.Position) + " watched";
        var minutes = (int)Math.Ceiling(Math.Clamp(movie.Duration - movie.Position,1,31_536_000)/60);
        if (minutes < 60) return $"{minutes} min left";
        return $"{minutes/60}h" + (minutes%60 > 0 ? $" {minutes%60}m" : "") + " left";
    }

    private Control ResumeCard(Movie movie,int columns)
    {
        var film = movie.Selection.Film;
        var episode = LocalLibrary.Identify(movie);
        var label = episode?.Show ?? movie.Name;
        var caption = Format.Join(episode?.Episode.Code,TimeLeft(movie));
        var artView = art.Picture(film?.Background,0,true,720,label);
        var shade = new Border { Background=VerticalFade((0,"#00000000"),(.28,"#00000000"),(.77,"#BB040508"),(1,"#F507080C")) };
        var icon = Box(IconOf("play",14,Dark).Centered(),Ink,0,18);
        icon.Width=icon.Height=34;
        var labels = Stack(4,Txt(label,16,Ink,SemiBold),Txt(caption,12.5,Brush("#DFE0E6"),Medium));
        var info = Columns("Auto,*",11,icon,labels);
        var bar = Bar(movie.Progress);
        bar.Height=4; bar.Background=Brush("#50FFFFFF");
        var overlay = Stack(14,info,bar).Align(HorizontalAlignment.Stretch,VerticalAlignment.Bottom).MarginOf(16,0,16,14);
        var tile = Box(Layers(artView,shade,overlay),Tile,0,14,Hairline);
        tile.Height=Math.Clamp(((Usable-16*(columns-1))/columns)*.5,132,208);
        tile.ClipToBounds=true;
        return Click(tile,"Continue " + movie.Name,() => Play(movie)).Align(HorizontalAlignment.Stretch).Hint(movie.PlaybackTitle);
    }
}
