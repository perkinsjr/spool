namespace Spool;

internal sealed partial class MainWindow
{
    private readonly BrowseState browse = new();
    private readonly Border catalogStatus = new();
    private readonly Dictionary<CatalogFeed,CatalogListing> searches = [];
    private readonly string[] genres = ["All genres","Action","Adventure","Animation","Biography","Comedy","Crime","Documentary",
        "Drama","Family","Fantasy","History","Horror","Mystery","Romance","Sci-Fi","Sport","Thriller","War","Western"];
    private int spotlight;
    private int episodeLimit = 48;

    private void RefreshCatalog(bool force = false)
    {
        if (!started || closing) return;
        if (force) searches.Clear();
        _ = browse.Refresh(session.Catalog,DateTimeOffset.Now,Lifetime,force);
        UpdateCatalogStatus();
    }

    private void UpdateCatalogStatus()
    {
        catalogStatus.IsVisible = route.Page is Page.Discover or Page.Movies or Page.Shows;
        if (!catalogStatus.IsVisible) return;
        var feeds = route.Page switch
        {
            Page.Movies => browse.Calendar.Feeds(Kind.Movie,browse.Filters[0]),
            Page.Shows => browse.Calendar.Feeds(Kind.Series,browse.Filters[1]),
            _ => browse.Calendar.Home
        };
        var status = browse.Status(feeds);
        var text = status.Busy ? "Refreshing…" : status.Failed ? "Refresh failed" :
            status.Date is {} date ? BrowseState.Age(date,browse.Now) : "Refresh";
        var color = status.Failed && !status.Busy ? Accent : Soft;
        var button = Click(Row(8,Txt(text,12,color,Medium),IconOf("refresh",16,color)),
            "Refresh catalog",() => RefreshCatalog(true),"ghost");
        button.IsEnabled = !status.Busy;
        catalogStatus.Child = button.Hint(status.Date is {} last ? $"Refresh catalog\nLast successful check {last.LocalDateTime:G}" : "Refresh catalog");
    }

    private ComboBox SortMenu(SortSection section)
    {
        var options=section.Options();
        var current=State.OrderFor(section);
        var menu=Options(options.Select(order => order switch
        {
            MediaSort.Recent => "Recently added",
            MediaSort.Played => "Last played",
            MediaSort.Size => "File size",
            MediaSort.Newest => "Release date · Newest",
            MediaSort.Oldest => "Release date · Oldest",
            MediaSort.Title => "Title A–Z",
            MediaSort.ReverseTitle => "Title Z–A",
            MediaSort.Rating => "Highest rated",
            _ => order.ToString()
        }),Array.IndexOf(options,current),i =>
        {
            if (options[i] == current) return;
            State.SortOrders[section.ToString()]=options[i].ToString();
            session.Save(false);
            Draw();
        },"Sort by");
        return menu.Hint(section is SortSection.Movies or SortSection.Shows or SortSection.Search
            ? "Sort loaded titles" : "Sort by");
    }

    private CatalogListing SearchListing(CatalogFeed key)
    {
        if (!searches.TryGetValue(key,out var list) || list.NeedsRefresh(DateTimeOffset.Now) && list.Error == null)
        {
            if (searches.Count >= 32 && searches.Keys.FirstOrDefault(k => k.Query != route.Query) is {} old)
                searches.Remove(old);
            searches[key] = list = new(key);
            _ = LoadListing(list);
        }
        return list;
    }

    private async Task LoadListing(CatalogListing list, bool more = false)
    {
        var ct = list.Feed.Query == "" ? Lifetime : loading.Token;
        var task = list.Load(session.Catalog,DateTimeOffset.Now,ct,more);
        Redraw();
        await task;
        if (!ct.IsCancellationRequested && route.Page is Page.Discover or Page.Movies or Page.Shows or Page.Search) Redraw();
    }

    private static Control Heading(string title, Control? action = null) =>
        Columns("*,Auto",12,Display(title,33),action ?? new Border()).MarginOf(0,8,0,3);
    private static Control ShelfHeading(string name, Action? more = null)
    {
        var link = more == null ? null : Click(Row(6,Txt("See all",13,Soft,Medium),IconOf("next",13,Soft)),
            "See all",more,"ghost").Hint("See all · " + name);
        if (link != null) link.Padding = new Thickness(9,7,1,7);
        return Columns("*,Auto",10,Display(name,23),link ?? (Control)new Border());
    }
    private Control DiscoverView()
    {
        var root = Stack(28,Feature());
        var capacity = Usable < 770 ? 2 : Usable > 1390 ? 4 : 3;
        var resume = State.Movies.Where(m => m.Resume).OrderByDescending(m => m.Played).Take(capacity).ToList();
        if (resume.Count > 0)
        {
            int columns = Math.Max(2,Math.Max(capacity-1,resume.Count));
            var tiles = resume.Select(movie => ResumeCard(movie,columns)).ToArray();
            root.Children.Add(Stack(14,ShelfHeading("Continue watching",() => Go(Page.Library)),
                Columns(string.Join(',',Enumerable.Repeat("*",columns)),16,tiles)));
        }
        root.Children.Add(Shelf("New movie releases",Kind.Movie,BrowseTab.Releases));
        root.Children.Add(Shelf("Recently aired episodes",Kind.Series,BrowseTab.Aired));
        root.Children.Add(Shelf("New TV shows",Kind.Series,BrowseTab.Releases));
        root.Children.Add(Shelf("Popular movies",Kind.Movie,BrowseTab.All));
        root.Children.Add(Shelf("Popular TV shows",Kind.Series,BrowseTab.All));
        root.Children.Add(Stack(14,ShelfHeading("Blender open movies"),Posters(Film.OpenFilms)));
        return root;
    }

    private static Control Metadata(Film film)
    {
        var row = Row(8);
        if (film.Rating is not ("" or "0"))
            row.Children.Add(Row(5,IconOf("star",13,Gold),Txt(film.Rating,14,Ink,SemiBold)));
        var meta = Txt(film.Metadata,14,Brush("#E0E0E6"),Medium);
        return Columns("Auto,*",row.Children.Count > 0 ? 12 : 0,row,meta);
    }
    private Button BookmarkButton(Film film,bool expanded = false)
    {
        bool saved = State.Watchlist.Any(f => f.Key == film.Key);
        var hint = saved ? "Remove from Watchlist" : "Add to Watchlist";
        var icon = IconOf(saved ? "saved" : "bookmark",18,saved ? Accent : Ink);
        var content = expanded ? Row(8,icon,Txt(saved ? "In Watchlist" : "Watchlist",14,Ink,SemiBold)) : icon;
        var button = Click(content,hint,() =>
        {
            session.Bookmark(film);
            Toast(saved ? "Removed from Watchlist." : "Added to Watchlist.");
            Redraw();
        },"glass").Hint(hint);
        if (!expanded) button.Padding = new Thickness(10);
        return button;
    }
    private void OpenFilm(Film film, Episode? requested = null) => Go(Page.Detail,film:film,push:true,requested:requested);

    private Control Posters(IEnumerable<Film> films,MediaSort order = MediaSort.Popular) =>
        Cards(films.Select(f => (f,(AiredEpisode?)null)),order);

    private Control Cards(IEnumerable<(Film Film,AiredEpisode? Airing)> entries,MediaSort order)
    {
        int count = CountAcross;
        double width = (Usable-16*(count-1))/count;
        var list = Stack(24);
        foreach (var group in entries.Chunk(count))
        {
            var cards = new List<Control>();
            foreach (var (film,airing) in group)
            {
                var cover = art.Picture(film.Poster,fallback:film.Name);
                cover.Height = Math.Floor(width*1.47);
                var date = order.ByDate() ? film.ReleaseLabel : film.Year;
                var year = airing?.Label ?? (date != "" ? date : film.Kind switch
                {
                    Kind.Archive => "Archive",Kind.Series => "TV Show",_ => "Movie"
                });
                Control stars = airing == null && film.Rating is not ("" or "0")
                    ? Row(4,IconOf("star",11,Gold),Txt(film.Rating,12,Dim,Medium)) : new Border();
                var meta = Columns("*,Auto",5,Txt(year,12.5,Dim),stars);
                var button = Click(Stack(5,cover,Txt(film.Name,14.5,Ink,SemiBold).MarginOf(0,5,0,0),meta),
                    airing == null ? film.Name : $"{film.Name} · {airing.Label}",
                    () => OpenFilm(film,airing?.Episode)).Hint(Format.Join(film.Name,airing?.Episode.ToString(),airing == null ? film.Year : airing.Label));
                button.HorizontalAlignment = HorizontalAlignment.Stretch;
                var bookmark = BookmarkButton(film);
                bookmark.Padding = new Thickness(6);
                bookmark.Width=bookmark.Height=32;
                bookmark.Background=Brush("#DB0B0C10");
                bookmark.CornerRadius=new CornerRadius(16);
                bookmark.Align(HorizontalAlignment.Right,VerticalAlignment.Top).MarginOf(0,8,8,0);
                var card = Layers(button,bookmark);
                var saved = State.Watchlist.Any(item => item.Key == film.Key);
                bookmark.IsVisible = saved;
                card.PropertyChanged += (_,e) =>
                {
                    if (e.Property != IsPointerOverProperty && e.Property != IsKeyboardFocusWithinProperty) return;
                    var active = card.IsPointerOver || card.IsKeyboardFocusWithin;
                    bookmark.IsVisible = active || saved;
                    cover.BorderBrush = active ? Brush("#BBFFFFFF") : Hairline;
                };
                cards.Add(card);
            }
            list.Children.Add(Columns(string.Join(',',Enumerable.Repeat("*",count)),16,cards.ToArray()));
        }
        return list;
    }
    private Control Shelf(string label,Kind kind,BrowseTab tab)
    {
        var filter = new BrowseFilter(tab);
        return Stack(14,ShelfHeading(label,() =>
        {
            if (tab == BrowseTab.Aired) episodeLimit = 48;
            browse.Filters[(int)kind] = filter;
            RefreshCatalog();
            Go(kind == Kind.Movie ? Page.Movies : Page.Shows);
        }),CatalogGrid(kind,filter,true));
    }

    private Control CatalogGrid(Kind kind,BrowseFilter filter,bool preview)
    {
        var feeds = browse.Calendar.Feeds(kind,filter);
        var lists = browse.Lists(feeds);
        bool busy = lists.Length != feeds.Length || lists.Any(list => list.Loading);
        bool moreEpisodes = false;
        var stack = Stack(16);
        if (filter.Tab == BrowseTab.Aired)
        {
            var episodes = DiscoveryCalendar.RecentlyAired(lists.SelectMany(l => l.Page.Episodes),browse.Now,preview || filter.LatestOnly)
                .Take(preview ? CountAcross : episodeLimit + 1).ToArray();
            moreEpisodes = episodes.Length > episodeLimit;
            if (episodes.Length != 0)
                stack.Children.Add(Cards(episodes.Take(episodeLimit).Select(e => (e.Show,(AiredEpisode?)e)),MediaSort.Recent));
        }
        else
        {
            var films = lists.SelectMany(list => list.Page.Films);
            var order = preview ? MediaSort.Popular : State.OrderFor(kind == Kind.Movie ? SortSection.Movies : SortSection.Shows);
            if (filter.Tab == BrowseTab.Releases)
            {
                order = MediaSort.Newest;
                films = browse.Calendar.NewTitles(films);
            }
            else films = order.Titles(films);
            var items = films.Take(preview ? CountAcross : int.MaxValue).ToArray();
            if (items.Length > 0) stack.Children.Add(Posters(items,order));
        }
        if (busy)
        {
            if (stack.Children.Count == 0 || !preview) stack.Children.Add(Busy().Centered().MarginOf(0,35,0,15));
        }
        else if (lists.FirstOrDefault(l => l.Error != null) is {} failed)
            stack.Children.Add(ErrorRow(failed.Error!,() => _ = LoadListing(failed,failed.RetryMore)));
        else
        {
            if (stack.Children.Count == 0)
                stack.Children.Add(Txt(filter.Tab switch
                {
                    BrowseTab.Aired => "No episodes aired in the last 30 days in these results.",
                    BrowseTab.Releases => "No dated releases in the last 90 days in these results.",
                    _ => "No matches in these results. Try another year or genre."
                },14,Dim));
            var next = lists.FirstOrDefault(l => l.Page.HasMore && (filter.Tab != BrowseTab.Releases || l.Feed.Year != null));
            if (!preview && (moreEpisodes || next != null))
                stack.Children.Add(Btn("Load more",() =>
                {
                    if (filter.Tab == BrowseTab.Aired) episodeLimit += 48;
                    if (!moreEpisodes && next != null) _ = LoadListing(next,true);
                    else Redraw();
                }).Centered());
        }
        return stack;
    }

    private Control BrowseView(Kind kind)
    {
        int index = (int)kind;
        var filter = browse.Filters[index];
        void Change(BrowseFilter value)
        {
            if (value == filter) return;
            if (value.Tab == BrowseTab.Aired) episodeLimit = 48;
            browse.Filters[index] = value;
            RefreshCatalog();
            Draw();
        }
        string[] labels = kind == Kind.Movie ? ["All titles","New releases"] : ["All titles","New releases","Recently aired"];
        var tabs = Tabs(labels,(int)filter.Tab,n => Change(filter with { Tab=(BrowseTab)n }));
        var label = kind == Kind.Movie ? "Movies" : "TV Shows";
        var top = Stack(17);
        if (filter.Tab == BrowseTab.All)
        {
            var years = new[] { "All years" }.Concat(CatalogFeed.Years(kind,browse.Calendar.Today.Year).Select(y => y.ToString())).ToArray();
            var yearBox = Options(years,Array.IndexOf(years,filter.Year?.ToString() ?? years[0]),
                n => Change(filter with { Year=n == 0 ? null : int.Parse(years[n]) }),"Release year");
            var genresBox = Options(genres,Array.IndexOf(genres,filter.Genre == "" ? genres[0] : filter.Genre),
                n => Change(filter with { Genre=n == 0 ? "" : genres[n] }),"Genre");
            var sort = SortMenu(kind == Kind.Movie ? SortSection.Movies : SortSection.Shows);
            var controls = Row(9,genresBox,yearBox,sort);
            if (Usable < 680)
            {
                top.Children.Add(Heading(label));
                top.Children.Add(controls);
            }
            else top.Children.Add(Heading(label,controls));
            top.Children.Add(tabs);
        }
        else
        {
            var scope = filter.Tab == BrowseTab.Aired ? Options(new[] { "Latest per show","All episodes" },filter.LatestOnly ? 0 : 1,
                i => Change(filter with { LatestOnly=i == 0 }),"Episode view") : null;
            top.Children.Add(Heading(label,scope));
            top.Children.Add(Columns("*,Auto",10,tabs,Txt(filter.Tab == BrowseTab.Aired ? "Last 30 days" : "Last 90 days",13,Dim)));
        }
        top.Children.Add(CatalogGrid(kind,filter,false));
        return top;
    }

    private Control SearchResults(CatalogListing list,string label,int index)
    {
        var stack = Stack(14);
        var order = State.OrderFor(SortSection.Search);
        if (searchTab == 0)
            stack.Children.Add(ShelfHeading(label,list.Page.Films.Length > CountAcross ? () => { searchTab=index; Draw(); } : null));
        if (list.Page.Films.Length > 0)
            stack.Children.Add(Posters(list.SearchResults(order).Take(searchTab == 0 ? CountAcross : int.MaxValue),order));
        if (list.Loading) stack.Children.Add(Busy().Centered().MarginOf(0,35,0,15));
        else if (list.Error != null) stack.Children.Add(ErrorRow(list.Error,() => _ = LoadListing(list,list.RetryMore)));
        else if (list.Page.Films.Length == 0) stack.Children.Add(Txt("No matches",14,Soft));
        else if (searchTab != 0 && list.Page.HasMore)
            stack.Children.Add(Btn("Load more",() => _ = LoadListing(list,true)).Centered());
        return stack;
    }
    private Control LocalSearchRow(Movie movie)
    {
        var episode=LocalLibrary.Identify(movie);
        var title=episode?.Show ?? movie.Name;
        var subtitle=Format.Join(episode?.Episode.ToString(),Media.Extension(movie.Path).ToUpperInvariant(),Format.Bytes(movie.Bytes));
        var picture=art.Picture(movie.Selection.Film?.Background,8,true,200,title);
        picture.Width=88; picture.Height=50;
        var info=Stack(5,Txt(title,15,Ink,SemiBold),Txt(subtitle,13,Soft)).Hint(movie.PlaybackTitle);
        var actions=Row(15);
        if (movie.Resume)
        {
            var bar=Bar(movie.Progress); bar.Height=4;
            var progress=Stack(6,Txt(TimeLeft(movie),12,Soft,Medium).Centered(),bar);
            progress.Width=105;
            actions.Children.Add(progress);
        }
        var play=Btn(movie.Resume ? "Resume" : "Play",() => Play(movie),"play",movie.Resume ? "primary" : "");
        play.IsEnabled=File.Exists(movie.Path);
        play.Named((movie.Resume ? "Resume " : "Play ") + movie.PlaybackTitle);
        actions.Children.Add(play);
        return Box(Columns("Auto,*,Auto",15,picture,info.Align(HorizontalAlignment.Stretch),actions.MarginOf(0,0,6,0)),Tile,10,14,Rim);
    }

    private int searchTab;
    private Control SearchView()
    {
        string[] labels = ["All","Movies","TV shows","Internet Archive"];
        void Select(int n) { searchTab=n; Draw(); }
        var stack = Stack(20,Heading("Results for “" + route.Query + "”",SortMenu(SortSection.Search)),Tabs(labels,searchTab,Select));
        var results=Stack(20);
        if (searchTab == 0)
        {
            var matches=State.OrderFor(SortSection.Search).Videos(State.Movies.Where(m => m.Matches(route.Query))).ToArray();
            if (matches.Length > 0)
            {
                void OpenAll()
                {
                    libraryQuery=route.Query;
                    mediaTab=0;
                    Go(Page.Library,push:true);
                }
                var local=Stack(8,ShelfHeading("On This PC",matches.Length > 3 ? OpenAll : null));
                foreach (var movie in matches.Take(3)) local.Children.Add(LocalSearchRow(movie));
                results.Children.Add(local);
            }
        }
        var lists = Enum.GetValues<Kind>()
            .Where(kind => searchTab == 0 || searchTab == (int)kind + 1)
            .Select(kind => SearchListing(new CatalogFeed(kind,route.Query))).ToArray();
        if (results.Children.Count > 0 || lists.Any(list => list.Page.Films.Length > 0 || list.Loading || list.Error != null))
        {
            var relevance = State.OrderFor(SortSection.Search) == MediaSort.Relevance;
            foreach (var list in lists.OrderByDescending(list => relevance && list.HasExactMatch))
            {
                int i = (int)list.Feed.Kind + 1;
                results.Children.Add(SearchResults(list,labels[i],i));
            }
        }
        stack.Children.Add(results.Children.Count > 0 ? results :
            Empty("search","No titles found","Try a different title, another category or a direct link.",Btn("Add link",() => AddLink(),"plus")));
        return stack;
    }
    private int watchTab;
    private string watchQuery = "";
    private Control WatchlistView()
    {
        var order=State.OrderFor(SortSection.Watchlist);
        if (State.Watchlist.Count == 0)
        {
            watchTab=0;
            watchQuery="";
            return Stack(21,Heading("Watchlist"),Empty("bookmark","Save something for later",
                "Use the bookmark on a movie or TV show to keep it here.",Btn("Browse titles",() => Go(Page.Discover),"discover","primary")));
        }
        string[] labels = State.Watchlist.Any(f => f.Kind == Kind.Archive)
            ? ["All titles","Movies","TV Shows","Internet Archive"] : ["All titles","Movies","TV Shows"];
        if (watchTab >= labels.Length) watchTab=0;
        var tabs = Tabs(labels,watchTab,index => { watchTab=index; Draw(); });
        var filter = FilterField("Filter watchlist",watchQuery);
        var results = new Border();
        void Refresh()
        {
            var titles = State.Watchlist.Where(f => (watchTab == 0 || (int)f.Kind == watchTab-1)
                && f.Name.Contains(watchQuery.Trim(),StringComparison.OrdinalIgnoreCase)).ToArray();
            results.Child = titles.Length > 0 ? Posters(order.Titles(titles),order) :
                Empty("search","No matches","Try another title or clear your filters.",
                    Btn("Show all",() => { watchQuery=""; watchTab=0; Draw(); }));
        }
        filter.TextChanged += (_,_) =>
        {
            if ((filter.Text ?? "") == watchQuery) return;
            watchQuery=filter.Text ?? "";
            Refresh();
        };
        Refresh();
        var controls = labels.Length > 3 && Usable < 670 ? (Control)Stack(10,tabs,filter.StartAt()) : Columns("*,Auto",10,tabs,filter);
        return Stack(20,Heading("Watchlist",SortMenu(SortSection.Watchlist)),controls,results);
    }
}
