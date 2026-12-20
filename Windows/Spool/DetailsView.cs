namespace Spool;

internal sealed partial class MainWindow
{
    private Details? detail;
    private Episode? episode;
    private Release[] sources = [];
    private HashSet<string> cached = [];
    private string? sourceError, detailError, cacheError;
    private bool looking, checkingCache, gettingDetails, manualEpisode;
    private int quality, order;
    private bool cachedOnly;
    private CancellationTokenSource sourceRequest = new();

    private async void StartDetails(Film film)
    {
        var ct = loading.Token;
        detail = null;
        detailError = cacheError = sourceError = null;
        manualEpisode = cachedOnly = looking = checkingCache = false;
        sources = [];
        quality = order = 0;
        episode = null;
        gettingDetails = true;
        if (film.Kind != Kind.Series) Lookup(film);
        try
        {
            var result = await session.Catalog.Details(film,ct);
            if (ct.IsCancellationRequested) return;
            detail = result;
        }
        catch (Exception ex)
        {
            if (ct.IsCancellationRequested) return;
            detailError = UserError.Explain(ex);
        }
        if (ct.IsCancellationRequested) return;
        gettingDetails=false;
        if (film.Kind == Kind.Series)
        {
            var requested = route.Requested;
            episode = requested == null ? detail?.Episodes.FirstOrDefault() ?? new(1,1)
                : detail?.Episodes.FirstOrDefault(e => e.Code == requested.Code) ?? requested;
            manualEpisode = detail?.Episodes.Any(e => e.Code == episode.Code) != true;
            Lookup(film);
        }
        Redraw();
    }
    private async void Lookup(Film film)
    {
        sourceRequest.Cancel();
        sourceRequest.Dispose();
        sourceRequest = CancellationTokenSource.CreateLinkedTokenSource(loading.Token);
        var ct = sourceRequest.Token;
        sources = Catalog.OpenSources(film).ToArray();
        looking = true; checkingCache = false; sourceError = cacheError = null; cached.Clear();
        Redraw();
        try
        {
            var result = await session.Catalog.Releases(film,episode,ct);
            if (ct.IsCancellationRequested) return;
            sources = [.. sources,.. result];
        }
        catch (Exception ex)
        {
            if (ct.IsCancellationRequested) return;
            sourceError = UserError.Explain(ex);
        }
        looking = false;
        if (session.Account != null && sources.Any(r => r.Input.Hash != null))
        {
            checkingCache = true;
            Redraw();
            try
            {
                var found = await session.Cached(sources,ct);
                if (ct.IsCancellationRequested) return;
                cached = found;
            }
            catch (Exception ex)
            {
                if (ct.IsCancellationRequested) return;
                cacheError = UserError.Explain(ex);
            }
            checkingCache = false;
        }
        Redraw();
    }
    private Control DetailView(Film initial)
    {
        var film = detail?.Title ?? initial;
        var cover = art.Picture(film.Poster,13);
        cover.Width=Usable < 700 ? 124 : 148;
        cover.Height=cover.Width*1.5;
        var type = film.Kind switch { Kind.Series => "TV show", Kind.Archive => "Internet Archive", _ => "Movie" };
        var info = Stack(11,Row(8,IconOf(film.Kind == Kind.Series ? "tv" : "movies",15,Accent),Eyebrow(type,Accent)),
            Display(film.Name,Usable < 700 ? 34 : 42,2).Hint(film.Name),Metadata(film));
        if (!string.IsNullOrWhiteSpace(film.Overview))
            info.Children.Add(Copy(film.Overview,Brush("#E0E1E7"),3).Hint(film.Overview));
        if (detail?.Cast.Length > 0)
        {
            var cast = "With " + string.Join(", ",detail.Cast.Take(4));
            info.Children.Add(Txt(cast,13,Soft).Hint(cast));
        }
        var actions = Row(10);
        if (State.Movies.FirstOrDefault(m => m.Selection.Film?.Key == film.Key && m.Selection.Episode?.Code == episode?.Code) is {} local)
        {
            var label = (local.Resume ? "Resume" : "Play") + (episode != null ? " " + episode.Code : "");
            var play = Btn(label,() => Play(local),"play","primary");
            play.IsEnabled=File.Exists(local.Path);
            actions.Children.Add(play);
        }
        actions.Children.Add(BookmarkButton(film,true));
        info.Children.Add(actions.MarginOf(0,5,0,0));
        info.MaxWidth=510;
        var content = Columns("Auto,*",25,cover.Centered(),info.StartAt()).MarginOf(Gutter,ToolbarHeight + 24,Gutter,22);
        var header = Layers(Backdrop(film,true),content).MarginOf(-Gutter,0,-Gutter,0);
        var stack = Stack(20,header);
        if (detailError != null) stack.Children.Add(ErrorRow(detailError,() => { StartDetails(initial); Redraw(); }));
        if (film.Kind == Kind.Series)
        {
            if (gettingDetails) { stack.Children.Add(Busy().Centered()); return stack; }
            stack.Children.Add(Episodes(film));
        }
        string[] filters = ["All qualities","4K","1080p","720p","480p"];
        string[] sorts = ["Recommended","Most seeders","Highest quality"];
        var qualityBox = Options(filters,quality,n => { quality=n; Redraw(); },"Quality");
        var sortBox = Options(sorts,order,n => { order=n; Redraw(); },"Source order");
        var tools = Row(9,qualityBox,sortBox);
        if (session.Account != null)
        {
            var check = new CheckBox { Content="Cached", IsChecked=cachedOnly, FontSize=13, Foreground=Soft }.Hint("Show sources already available on TorBox");
            check.IsCheckedChanged += (_,_) => { cachedOnly=check.IsChecked == true; Redraw(); };
            tools.Children.Add(check);
        }
        var refresh = Tool("refresh","Refresh downloads",() => Lookup(film));
        tools.Children.Add(refresh);
        var heading = Display("Sources",23);
        stack.Children.Add(Usable >= 686 ? Columns("*,Auto",12,heading,tools) : Stack(10,heading,tools));
        if (sourceError != null || cacheError != null)
            stack.Children.Add(ErrorRow(sourceError ?? "Cache check failed. " + cacheError,() => Lookup(film)));
        if (looking || checkingCache)
            stack.Children.Add(Row(14,Busy(),Txt(looking ? "Finding sources…" : "Checking TorBox cache…",13,Dim)));
        bool Hit(Release r) => r.Input.Hash is {} hash && cached.Contains(hash);
        var visible = sources.Where(r => (quality == 0 || r.Quality == filters[quality]) && (!cachedOnly || Hit(r)));
        visible = order switch
        {
            1 => visible.OrderByDescending(r => r.Seeds),
            2 => visible.OrderByDescending(r => r.Rank).ThenByDescending(r => r.Seeds),
            _ => visible.OrderByDescending(r => r.Input.PublicVideo && r.Provider == "W3C").ThenByDescending(Hit)
        };
        var list = Stack(0);
        foreach (var release in visible)
        {
            var label = Txt(release.Name,14,Ink,SemiBold).Hint(release.Name);
            var stats = Format.Join(release.Provider, release.Input.Label, release.Bytes > 0 ? Format.Bytes(release.Bytes) : release.Size,
                release.Seeds is {} seeds ? $"{seeds:N0} seeders" : null);
            var row = Stack(6,label,Txt(stats,12.5,Dim).Hint(stats)).Align(HorizontalAlignment.Stretch);
            var badges = Row(7);
            if (Hit(release)) badges.Children.Add(Chip("Cached",Good,Brush("#163329")));
            var qualityLabel = release.Quality != "" ? release.Quality : release.Input.Label;
            var badge = Chip(qualityLabel,release.Quality == "4K" ? Accent : Ink,release.Quality == "4K" ? Brush("#392721") : Raised);
            badge.Width=64; badge.Height=34; badge.CornerRadius = new CornerRadius(9);
            badge.Child!.HorizontalAlignment = HorizontalAlignment.Center;
            if (release.Input.PublicVideo) badges.Children.Add(Chip("Direct",Good,Brush("#163329")));
            var download = Btn("Download",() => Confirm(release,new(film,episode,release.Filename)),"download");
            if (list.Children.Count > 0) list.Children.Add(new Border { Height=1,Background=Rim }.MarginOf(16,0,16,0));
            list.Children.Add(Columns("Auto,*,Auto,Auto",15,badge,row,badges,download).MarginOf(16,16,16,16));
        }
        if (list.Children.Count > 0) stack.Children.Add(Box(list,Tile,0,14,Rim));
        else if (!looking && !checkingCache && sourceError == null)
        {
            bool filtered = quality > 0 || cachedOnly;
            stack.Children.Add(Empty("search",filtered ? "No matching downloads" : "No downloads found",
                filtered ? "Try another quality or include uncached files." : "Choose another episode or add a link from a source you trust.",
                filtered ? Btn("Clear filters",() => { quality=0; cachedOnly=false; Redraw(); }) : Btn("Add link",() => AddLink(),"plus")));
        }
        return stack;
    }
    private Control Episodes(Film film)
    {
        var all = detail?.Episodes ?? [];
        var current = episode ?? new Episode(1,1);
        void Select(Episode next) { episode=next; quality=0; Lookup(film); }
        if (manualEpisode || all.Length == 0)
        {
            var season = new NumericUpDown { Minimum=0,Maximum=999,FormatString="0",Value=current.Season,Width=96 }.Named("Season");
            var number = new NumericUpDown { Minimum=0,Maximum=9999,FormatString="0",Value=current.Number,Width=102 }.Named("Episode");
            var action = Btn("Find",() => Select(new Episode((int)(season.Value ?? 1),(int)(number.Value ?? 1))),"search");
            var controls = Row(10,Txt("Season",13,Soft),season,Txt("Episode",13,Soft),number,action);
            if (all.Length > 0) controls.Children.Add(Btn("Use list",() => { manualEpisode=false; Select(all[0]); },style:"ghost"));
            return controls;
        }
        int[] seasons = all.Select(e => e.Season).Distinct().ToArray();
        var available = all.Where(e => e.Season == current.Season).ToArray();
        var selectSeason = Options(seasons.Select(n => n == 0 ? "Specials" : $"Season {n}"),Array.IndexOf(seasons,current.Season),
            n => Select(all.First(e => e.Season == seasons[n])),"Season");
        var selectEpisode = Options(available,Array.FindIndex(available,e => e.Code == current.Code),n => Select(available[n]),"Episode");
        selectEpisode.HorizontalAlignment = HorizontalAlignment.Stretch;
        selectEpisode.HorizontalContentAlignment=HorizontalAlignment.Left;
        var seasonDownload = new Season(detail!,current.Season);
        var download = Btn("Download season",() => DownloadSeason(seasonDownload),"download","primary");
        var manual = Btn("Enter manually",() => { manualEpisode=true; Redraw(); },style:"ghost",tint:Dim);
        var position = Array.IndexOf(available,current);
        var previous = Tool("prev","Previous episode",() => Select(available[position-1]),size:16);
        var next = Tool("next","Next episode",() => Select(available[position+1]),size:16);
        previous.IsEnabled = position > 0;
        next.IsEnabled = position >= 0 && position+1 < available.Length;
        var navigation = Row(4,previous,next);
        selectEpisode.MaxWidth=360;
        selectEpisode.HorizontalAlignment=HorizontalAlignment.Left;
        selectEpisode.Width=Math.Clamp(Usable-(Usable >= 830 ? 540 : 240),165,360);
        var controlsRow = Usable >= 830 ? (Control)Columns("Auto,*,Auto",10,selectSeason,selectEpisode,Row(12,manual,navigation,download))
            : Stack(10,Columns("Auto,*,Auto",10,selectSeason,selectEpisode,navigation),Columns("*,Auto",10,manual.StartAt(),download));
        return Stack(19,controlsRow,new Border { Height=1,Background=Rim });
    }
}
