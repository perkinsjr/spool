namespace Spool;

internal sealed partial class MainWindow
{
    private sealed record ListingKey(Kind Kind, string Query, string Genre);
    private sealed class Listing
    {
        public List<Film> Films { get; } = [];
        public int Offset;
        public bool Complete, Loading;
        public string? Error;
    }
    private readonly Dictionary<ListingKey,Listing> listings = [];
    private readonly string[] genres = ["All genres","Action","Adventure","Animation","Comedy","Crime","Documentary",
        "Drama","Family","Fantasy","History","Horror","Mystery","Romance","Sci-Fi","Thriller","War","Western"];
    private readonly int[] genreSelection = [0,0];
    private int spotlight;

    private Listing GetListing(ListingKey key)
    {
        if (!listings.TryGetValue(key,out var list))
        {
            if (listings.Count >= 32)
            {
                var old = listings.Keys.FirstOrDefault(k => k.Query != "" && k.Query != route.Query);
                if (old != null) listings.Remove(old);
            }
            listings[key] = list = new();
        }
        if (list.Offset == 0 && !list.Complete && !list.Loading && list.Error == null) _ = LoadListing(key,list);
        return list;
    }
    private async Task LoadListing(ListingKey key, Listing list)
    {
        if (list.Loading) return;
        list.Loading = true;
        list.Error = null;
        var ct = loading.Token;
        try
        {
            var page = await session.Catalog.Browse(key.Kind,key.Query,key.Genre,list.Offset,ct);
            if (ct.IsCancellationRequested) return;
            int before = list.Films.Count;
            var existing = list.Films.Select(f => f.Key).ToHashSet();
            list.Films.AddRange(page.Where(f => existing.Add(f.Key)));
            list.Offset += page.Length;
            list.Complete = before == list.Films.Count || page.Length < (key.Kind == Kind.Archive ? 30 : 100);
        }
        catch (Exception ex)
        {
            if (!ct.IsCancellationRequested)
            {
                list.Error=UserError.Explain(ex);
                if (key.Kind == Kind.Movie && key.Query != "")
                    list.Films.AddRange(Film.OpenFilms.Where(f => f.Name.Contains(key.Query,StringComparison.OrdinalIgnoreCase) &&
                        list.Films.All(m => m.Id != f.Id)));
            }
        }
        finally { list.Loading=false; Redraw(); }
    }
    private static Control Heading(string title, Control? action = null) =>
        Columns("*,Auto",12,Txt(title,27,Ink,Bold),action ?? new Border()).MarginOf(0,8,0,3);
    private static Control ShelfHeading(string name, Action? more = null) =>
        Columns("*,Auto",10,Txt(name,20,Ink,SemiBold),more == null ? new Border() : Btn("See all",more,"next","ghost",Dim));
    private Control DiscoverView()
    {
        var root = Stack(25,Feature());
        var resume = State.Movies.Where(m => m.Resume).OrderByDescending(m => m.Played).Take(Usable < 780 ? 2 : 3).ToList();
        if (resume.Count > 0)
        {
            var tiles = new List<Control>();
            foreach (var movie in resume)
            {
                var thumb = art.Picture(movie.Selection.Film?.Poster,6);
                thumb.Width=49; thumb.Height=68;
                var info = Stack(6,Txt(movie.Name,14,Ink,SemiBold),Txt(Format.Time(movie.Duration - movie.Position) + " left",12,Dim),Bar(movie.Progress));
                var row = Columns("Auto,*,Auto",12,thumb,info.Align(HorizontalAlignment.Stretch),IconOf("play",18,Accent));
                tiles.Add(Click(Box(row,Tile,12,10,Rim),"Continue " + movie.Name,() => Play(movie)));
            }
            while (tiles.Count < (Usable < 780 ? 2 : 3)) tiles.Add(new Border());
            root.Children.Add(Stack(11,ShelfHeading("Continue watching",() => Go(Page.Library)),Columns(string.Join(',',tiles.Select(_ => "*")),14,tiles.ToArray())));
        }
        root.Children.Add(Shelf("Popular movies",new(Kind.Movie,"",""),() => Go(Page.Movies)));
        root.Children.Add(Shelf("Popular TV shows",new(Kind.Series,"",""),() => Go(Page.Shows)));
        root.Children.Add(Stack(14,ShelfHeading("Blender open movies"),Posters(Film.OpenFilms)));
        return root;
    }

    private Control Feature()
    {
        var film = Film.Spotlight[spotlight];
        void Move(int index) { spotlight = (index + Film.Spotlight.Length) % Film.Spotlight.Length; Redraw(); }
        var background = art.Picture(film.Background,0,true);
        var fade = new Border { Background = Gradient((0,"#FD121316"),(.29,"#EE121316"),(.55,"#8E121316"),(.9,"#08121316")) };
        var tag = Row(7,Box(new Border { Width=6,Height=6 },Accent,0,3), Eyebrow("Spotlight",Accent));
        var label = Txt(film.Name,Usable > 800 ? 42 : 33,Ink,Bold);
        label.LetterSpacing = -1;
        var description = Copy(film.Overview,Soft,3);
        var more = Btn("Find downloads",() => OpenFilm(film),"download","primary",size:14);
        more.Padding = new Thickness(19,12);
        var saved = BookmarkButton(film);
        saved.Height=more.Height=43;
        saved.Width=44;
        var text = Stack(12,tag,label,Metadata(film),description.MarginOf(0,3,0,8),Row(10,more,saved));
        text.Width=Math.Min(435,Usable * .62);
        text.StartAt().MarginOf(Usable < 700 ? 24 : 35,18,8,18);
        var dots = Row(1);
        for (int i=0;i<Film.Spotlight.Length;i++)
        {
            int index=i;
            var dot = Box(new Border { Width=i == spotlight ? 18 : 6, Height=6 },i == spotlight ? Accent : Brush("#A6FFFFFF"),0,4);
            dots.Children.Add(Click(Box(dot,Brush("#00000000"),5),Film.Spotlight[i].Name,() => Move(index)));
        }
        var control = Box(Row(5,Tool("prev","Previous feature",() => Move(spotlight-1),"ghost",16),
            dots,Tool("next","Next feature",() => Move(spotlight+1),"ghost",16)),Brush("#B80D0D10"),2,20);
        control.Align(HorizontalAlignment.Right,VerticalAlignment.Bottom).MarginOf(0,0,20,18);
        var banner=Box(Layers(background,fade,text,control),Tile,0,16,Brush("#303035"));
        banner.Height=Math.Clamp(Usable*.337,315,405);
        banner.ClipToBounds=true;
        return banner;
    }
    private static Control Metadata(Film film)
    {
        var row = Row(8);
        if (!string.IsNullOrEmpty(film.Rating))
            row.Children.Add(Row(5,IconOf("star",13,Gold),Txt(film.Rating,13,Gold,SemiBold)));
        var meta = Txt(film.Metadata,13,Soft,Medium);
        return Columns("Auto,*",row.Children.Count > 0 ? 12 : 0,row,meta);
    }
    private Button BookmarkButton(Film film)
    {
        bool saved = State.Watchlist.Any(f => f.Key == film.Key);
        return Tool(saved ? "saved" : "bookmark",saved ? "Remove from Watchlist" : "Add to Watchlist",() =>
        {
            session.Bookmark(film);
            Toast(saved ? "Removed from Watchlist." : "Added to Watchlist.");
            Redraw();
        },"",19,saved ? Accent : Ink);
    }
    private void OpenFilm(Film film) => Go(Page.Detail,film:film,push:true);

    private Control Posters(IEnumerable<Film> films)
    {
        int count = CountAcross;
        double width = (Usable-16*(count-1))/count;
        var list = Stack(21);
        foreach (var group in films.Chunk(count))
        {
            var cards = new List<Control>();
            foreach (var film in group)
            {
                var cover = art.Picture(film.Poster);
                cover.Height = Math.Floor(width*1.47);
                var year = film.Kind == Kind.Archive ? Format.Join(film.Year,"Archive") : film.Year;
                var button = Click(Stack(6,cover,Txt(film.Name,14,Ink,SemiBold).MarginOf(0,4,0,0),
                    Txt(year,12.5,Dim)),film.Name,() => OpenFilm(film)).Hint(Format.Join(film.Name,film.Year));
                button.HorizontalAlignment = HorizontalAlignment.Stretch;
                var card = Layers(button);
                if (route.Page == Page.Watchlist)
                {
                    var remove = BookmarkButton(film);
                    remove.Padding = new Thickness(7);
                    remove.Align(HorizontalAlignment.Right,VerticalAlignment.Top).MarginOf(0,8,8,0);
                    card.Children.Add(remove);
                }
                cards.Add(card);
            }
            list.Children.Add(Columns(string.Join(',',Enumerable.Repeat("*",count)),16,cards.ToArray()));
        }
        return list;
    }
    private Control Shelf(string label, ListingKey key, Action? more = null)
    {
        var list = GetListing(key);
        var stack = Stack(12,ShelfHeading(label,list.Films.Count > CountAcross ? more : null));
        if (list.Films.Count > 0) stack.Children.Add(Posters(list.Films.Take(CountAcross)));
        else if (list.Loading)
        {
            var loadingRow = Enumerable.Range(0,CountAcross).Select(_ =>
                Box(new Border { Height = (Usable/CountAcross-14)*1.46 },Tile,0,9)).ToArray();
            stack.Children.Add(Columns(string.Join(',',loadingRow.Select(_ => "*")),16,loadingRow));
        }
        else if (list.Error == null) stack.Children.Add(Txt("No matches",14,Dim));
        if (list.Error != null) stack.Children.Add(ErrorRow(list.Error,() => { _ = LoadListing(key,list); Redraw(); }));
        return stack;
    }
    private Control Results(ListingKey key)
    {
        var list = GetListing(key);
        var stack = Stack(18,Posters(list.Films));
        if (list.Error != null) stack.Children.Add(ErrorRow(list.Error,() => { _ = LoadListing(key,list); Redraw(); }));
        else if (list.Loading) stack.Children.Add(Busy().Centered().MarginOf(0,35,0,15));
        else if (list.Films.Count == 0) stack.Children.Add(Empty("search","No titles found","Try a different title, another category or a direct link.",Btn("Add link",() => AddLink(),"plus")));
        else if (!list.Complete) stack.Children.Add(Btn("Load more",() => { _ = LoadListing(key,list); Redraw(); }).Centered());
        return stack;
    }
    private Control BrowseView(Kind kind)
    {
        int i = (int)kind;
        int selected = genreSelection[i];
        var genresBox = Options(genres,selected,n => { genreSelection[i]=n; Draw(); },"Genre");
        return Stack(21,Heading(kind == Kind.Movie ? "Movies" : "TV Shows",genresBox),
            Results(new(kind,"",selected == 0 ? "" : genres[selected])));
    }
    private int searchTab;
    private Control SearchView()
    {
        string[] labels = ["All","Movies","TV shows","Internet Archive"];
        void Select(int n) { searchTab=n; Draw(); }
        var stack = Stack(20,Heading("Results for “" + route.Query + "”"),Tabs(labels,searchTab,Select));
        for (int i=1;i<=3;i++)
        {
            int index = i;
            var key = new ListingKey((Kind)(i-1),route.Query,"");
            if (searchTab == 0) stack.Children.Add(Shelf(labels[i],key,() => Select(index)));
            else if (searchTab == i) stack.Children.Add(Results(key));
        }
        return stack;
    }
    private Control WatchlistView() => Stack(21,Heading("Watchlist"),State.Watchlist.Count == 0
        ? Empty("bookmark","Keep titles for later","Use the bookmark on a movie or TV show to add it here.",Btn("Discover titles",() => Go(Page.Discover),"discover","primary"))
        : Posters(State.Watchlist));
}
