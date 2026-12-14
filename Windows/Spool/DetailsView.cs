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
            episode = detail?.Episodes.FirstOrDefault() ?? new(1,1);
            manualEpisode = detail?.Episodes.Length is null or 0;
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
        var cover = art.Picture(film.Poster,10);
        cover.Width=140; cover.Height=207;
        var title = Txt(film.Name,28,Ink,Bold,true,2);
        var info = Stack(11,Eyebrow(film.Kind switch { Kind.Series => "TV show", Kind.Archive => "Internet Archive", _ => "Movie" },Accent),
            Columns("*,Auto",10,title,BookmarkButton(film)),Metadata(film));
        if (!string.IsNullOrWhiteSpace(film.Overview)) info.Children.Add(Copy(film.Overview,Soft,4).Hint(film.Overview));
        if (detail?.Cast.Length > 0) info.Children.Add(Txt("With " + string.Join(", ",detail.Cast.Take(4)),13,Dim));
        var stack = Stack(19,Columns("Auto,*",24,cover,info.Align(HorizontalAlignment.Stretch)).MarginOf(0,6,0,5));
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
        var heading = Txt("Downloads",20,Ink,SemiBold);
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
        var list = Stack(9);
        foreach (var release in visible)
        {
            var label = Txt(release.Name,14,Ink,SemiBold).Hint(release.Name);
            var stats = Format.Join(release.Provider, release.Input.Label, release.Bytes > 0 ? Format.Bytes(release.Bytes) : release.Size,
                release.Seeds is {} seeds ? $"{seeds:N0} seeders" : null);
            var row = Stack(6,label,Txt(stats,12.5,Dim).Hint(stats)).Align(HorizontalAlignment.Stretch);
            var badges = Row(7);
            if (Hit(release)) badges.Children.Add(Chip("Cached",Good,Brush("#163329")));
            if (release.Quality != "") badges.Children.Add(Chip(release.Quality));
            if (release.Input.PublicVideo) badges.Children.Add(Chip("Direct",Good,Brush("#163329")));
            var download = Btn("Download",() => Confirm(release,new(film,episode,release.Filename)),"download");
            list.Children.Add(Box(Columns("*,Auto,Auto",14,row,badges,download),Tile,15,11,Rim));
        }
        if (list.Children.Count == 0 && !looking && !checkingCache && sourceError == null)
        {
            bool filtered = quality > 0 || cachedOnly;
            list.Children.Add(Empty("search",filtered ? "No matching downloads" : "No downloads found",
                filtered ? "Try another quality or include uncached files." : "Choose another episode or add a link from a source you trust.",
                filtered ? Btn("Clear filters",() => { quality=0; cachedOnly=false; Redraw(); }) : Btn("Add link",() => AddLink(),"plus")));
        }
        stack.Children.Add(list);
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
        return Usable >= 700 ? Columns("Auto,*,Auto,Auto",10,selectSeason,selectEpisode,manual,download)
            : Stack(9,Columns("Auto,*,Auto",10,selectSeason,selectEpisode,download),manual.StartAt());
    }
}
