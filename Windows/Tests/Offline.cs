using Spool;
using System.Net;
using System.Text.Json;
using System.Collections.Concurrent;

internal static class Offline
{
    private static int count;
    private const string Token=MockTorBox.Token;
    private static void Check(bool ok,string description)
    {
        if (!ok) throw new UserError(description);
        count++;
    }
    private static async Task Throws(Func<Task> action,string description)
    {
        try { await action(); }
        catch (UserError ex)
        {
            Check(!ex.Message.Contains(Token),description + " leaked an API token");
            return;
        }
        throw new UserError(description + " did not fail");
    }
    private static async Task Until(Func<bool> predicate,string description)
    {
        for (int i=0; i<600 && !predicate(); i++) await Task.Delay(10);
        Check(predicate(),description);
    }
    private sealed class Preference : ILaunchPreference
    {
        public bool Enabled { get; set; }
    }
    private sealed class Memory : Spool.ICredentials
    {
        public string? Value;
        public int Reads, Saves;
        public bool FailRemoval, FailSave, FailLoad;
        public void Forget()
        {
            if (FailRemoval) throw new UnauthorizedAccessException(Token);
            Value=null;
        }
        public string? Load()
        {
            Reads++;
            if (FailLoad) throw new IOException(Token);
            return Value;
        }
        public void Save(string key)
        {
            if (FailSave) throw new IOException(Token);
            Saves++;
            Value=key;
        }
    }
    private sealed class Handler(Func<HttpRequestMessage,HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage message,CancellationToken ct)
            => Task.FromResult(respond(message));
    }
    // Simulate the desktop dispatcher so state transitions are deterministic across awaits.
    private sealed class Dispatcher : SynchronizationContext
    {
        private readonly BlockingCollection<(SendOrPostCallback Fn, object? State)> messages = [];
        public override void Post(SendOrPostCallback d,object? state) => messages.Add((d,state));
        public void Run(Func<Task> start)
        {
            var previous=Current;
            SetSynchronizationContext(this);
            try
            {
                Task task=start();
                while (!task.IsCompleted)
                    if (messages.TryTake(out var msg,100)) msg.Fn(msg.State);
                task.GetAwaiter().GetResult();
            }
            finally { SetSynchronizationContext(previous); }
        }
    }
    public static void Run(string folder) => new Dispatcher().Run(async () =>
    {
        await Input();
        Console.WriteLine("PASS  Media, filename, episode and URL policies");
        await Discovery();
        Console.WriteLine("PASS  New releases, local calendar dates, aired episodes, Spotlight, paging and refresh");
        await TitleSearch();
        Console.WriteLine("PASS  Search relevance, independent timeouts, recovery and cancellation");
        await Security(Path.Combine(folder,"security"));
        Console.WriteLine("PASS  Login persistence, app lock, cancellation, failed saves and deletion");
        await Cloud(folder);
        Console.WriteLine("PASS  TorBox authentication, creates, cache, torrent and web file contracts");
        await SeasonChecks(Path.Combine(folder,"season"));
        Console.WriteLine("PASS  Season scan, cached packs, opt-in, duplicate prevention, cancellation and local saving");
        LocalPlayback(Path.Combine(folder,"playback"));
        Console.WriteLine("PASS  Show grouping, season order, saved queue, duplicate copies, skipping and missing files");
        await SortingAndRemoval(Path.Combine(folder,"library"));
        Console.WriteLine("PASS  Browse order, dates, library preferences, removal, recycle cancellation and file checks");
        await GroupRemoval(Path.Combine(folder,"group-removal"));
        Console.WriteLine("PASS  Season and show removal, confirmation scope, partial moves and queue recovery");
        await TransferChecks(folder);
        Console.WriteLine("PASS  Redirects, signed tokens, link checks, sizes and resume");
        await Queue(Path.Combine(folder,"queue"));
        Console.WriteLine("PASS  Account isolation, automatic selection, pause, cancel, concurrency, restart and storage");
        await Cleanup(Path.Combine(folder,"cleanup"));
        Console.WriteLine("PASS  Account-specific TorBox cleanup, pack safety, failures, manual deletion and retries");
        Console.WriteLine($"PASS  {count} offline assertions");
    });
    private sealed class SearchHandler : HttpMessageHandler
    {
        public int Movies, Shows, Archive;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var uri = request.RequestUri!;
            if (request.Headers.Authorization != null) throw new Exception("Credential in public search");
            if (uri.Host == "archive.org")
            {
                Interlocked.Increment(ref Archive);
                await Task.Delay(Timeout.Infinite,ct);
            }
            if (uri.AbsolutePath.Contains("/series/"))
            {
                if (Interlocked.Increment(ref Shows) == 1) await Task.Delay(Timeout.Infinite,ct);
                return MockTorBox.Json(new { metas = new[] {
                    new { id="tt2", name="Dungeon" }, new { id="tt21621494", name="Delicious in Dungeon" },
                    new { id="tt3", name="Dungeon II" }
                }});
            }
            Interlocked.Increment(ref Movies);
            return MockTorBox.Json(new { metas = new[] { new { id="tt1", name="A Week in the Dungeon" } } });
        }
    }

    private static async Task TitleSearch()
    {
        var handler = new SearchHandler();
        using var network = new Network(handler);
        var catalog = new Catalog(network,TimeSpan.FromMilliseconds(100));
        const string query = "delicious in dungeon";
        var movies = new CatalogListing(new(Kind.Movie,query));
        var shows = new CatalogListing(new(Kind.Series,query));
        var archive = new CatalogListing(new(Kind.Archive,query));
        var now = DateTimeOffset.Now;
        var tasks = Task.WhenAll(movies.Load(catalog,now,default),shows.Load(catalog,now,default),archive.Load(catalog,now,default));
        Check(!movies.Loading && movies.Page.Films.Length == 1 && shows.Loading && archive.Loading,"Movies load independently");
        await tasks.WaitAsync(TimeSpan.FromSeconds(5));
        Check(handler is { Movies:1, Shows:2, Archive:2 },"Only stalled sources retry, once each");
        Check(!archive.Loading && archive.Error != null && !shows.Loading && shows.Error == null,"One timeout leaves the other sections usable");
        Check(shows.HasExactMatch && !movies.HasExactMatch,"Match a title regardless of case");
        Check(shows.SearchResults(MediaSort.Relevance).Select(f => f.Id).SequenceEqual(["tt21621494","tt2","tt3"]),"Exact title above loose matches");
        Check(shows.Page.Films.Select(f => f.Id).SequenceEqual(["tt2","tt21621494","tt3"]),"Provider order is preserved");
        Check(shows.SearchResults(MediaSort.ReverseTitle).First().Id=="tt3","Explicit sorting is respected");
        using var cancel = new CancellationTokenSource();
        var old = new CatalogListing(new(Kind.Archive,"Old title"));
        var pending = old.Load(catalog,now,cancel.Token);
        cancel.Cancel();
        await pending.WaitAsync(TimeSpan.FromSeconds(2));
        Check(!old.Loading && old.Error == null && handler.Archive == 3,"Editing a search cancels the request without retrying");
    }

    private static async Task Discovery()
    {
        var launch = new DateTimeOffset(2026,12,18,12,0,0,TimeSpan.Zero);
        var january = new DiscoveryCalendar(new(2027,1,2));
        Check(january.Releases(Kind.Movie).Select(f => f.Year).SequenceEqual([2027,2026]),"January includes previous year");
        Check(CatalogFeed.Years(Kind.Movie,2026).Last()==1920 && CatalogFeed.Years(Kind.Series,2026).Last()==1960,"Available release years");
        var first = new Film("tt3",Kind.Movie,"First",Released:january.Today.AddDays(-89));
        var second = new Film("tt4",Kind.Movie,"Second",Released:january.Today);
        Check(january.NewTitles([first,first with { Released=null },first with { Released=january.Today.AddDays(-90) },
            second,first,second with { Released=january.Today.AddDays(1) }]).SequenceEqual([second,first]),"New releases are unique and only include the past 90 days");
        var series = new Film("tt99",Kind.Series,"A show","2002–2010",Genres:["Comedy","Drama"]);
        Check(new CatalogFeed(Kind.Series,Genre:"drama",Year:2002).Matches(series) &&
            !new CatalogFeed(Kind.Series,Year:2010).Matches(series),"Filter by show premiere year and genre");
        Check(AiredEpisode.Timestamp("2026-12-18T07:00:00-05:00")==launch && AiredEpisode.Timestamp("bad")==null,"Honor air time offsets");
        Check(DiscoveryCalendar.Spotlight([],[]).SequenceEqual(Film.Spotlight),"Bundled fallback when offline");
        Check(AiredEpisode.Timestamp("2026-12-17")?.LocalDateTime.Day==17,"Date-only airings keep the local calendar date");
        var repeated = new CatalogPage([first],[],1,true);
        Check(!repeated.Append(repeated).HasMore,"A repeated result page ends pagination");
        Check(DiscoveryCalendar.Spotlight([first],[]).Single()==first,"Live selection without a description");
        int calls = 0;
        string response = "initial";
        using var network = new Network(new Handler(req =>
        {
            calls++;
            Check(req.Headers.Authorization == null && req.RequestUri!.Host=="v3-cinemeta.strem.io","Public feeds only");
            if (response=="offline") return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);
            if (response=="new") return MockTorBox.Json(new { metas=new[] { new { id="tt200",name="Replacement",description="New",releaseInfo="2026" } } });
            return req.RequestUri!.AbsolutePath switch
            {
                "/catalog/movie/top.json" => MockTorBox.Json(new { metas=new[] { new { id="tt1",name="Trending",description="Synopsis" } } }),
                "/catalog/series/top.json" or "/catalog/series/year/genre=2026.json" => MockTorBox.Json(new
                {
                    metas=new[] { new { id="tt2",name="Show",description="Synopsis",videos=new object[] {
                        new { season=1,number=1,name="Pilot",released="2026-12-01T09:00:00Z" },
                        new { season=2,episode=7,firstAired="2026-12-18T10:30:00.000Z" },
                        new { season=2,episode=8,released="2026-12-18T15:00:00Z" },
                        new { season=2,episode=9,released="bad" },
                        new { season=0,episode=1,released="2026-12-18T11:00:00Z" }
                    } } }
                }),
                "/catalog/movie/year/genre=2026.json" => MockTorBox.Json(new { metas=new[] {
                    new { id="tt3",name="Recent",released="2026-12-16" },new { id="tt4",name="Future",released="2026-12-19" },
                    new { id="tt5",name="Reissue",released="1993-02-23" } } }),
                _ => throw new UserError("Unexpected feed")
            };
        }));
        var catalog = new Catalog(network);
        var browse = new BrowseState();
        await browse.Refresh(catalog,launch,default);
        Check(calls==4 && browse.Status(browse.Calendar.Home)==(false,false,launch),"Startup loads four feeds once");
        Check(browse.Spotlight.Select(f => f.Id).SequenceEqual(["tt1","tt2"]),"Trending titles alternate");
        Check(browse.Calendar.NewTitles(browse.Lists(browse.Calendar.Releases(Kind.Movie)).Single().Page.Films).Single().Id=="tt3",
            "Exclude reissues and future movies");
        Check(browse.Calendar.NewTitles(browse.Lists(browse.Calendar.Releases(Kind.Series)).Single().Page.Films).Single().Id=="tt2",
            "Derive premiere day from dated first episode");
        var aired = browse.Lists(browse.Calendar.Feeds(Kind.Series,new(BrowseTab.Aired))).SelectMany(l => l.Page.Episodes);
        Check(DiscoveryCalendar.RecentlyAired(aired,launch,false).Select(i => i.Episode.Code).SequenceEqual(["S02E07","S01E01"]),
            "Deduplicate episodes and exclude specials, upcoming and missing dates");
        Check(DiscoveryCalendar.RecentlyAired(aired,launch.AddHours(3),true).Single().Episode.Code=="S02E08",
            "One per show on Discover as episodes air");
        response = "offline";
        await browse.Refresh(catalog,launch.AddHours(4).AddSeconds(-1),default);
        Check(calls==4,"Do not poll the network before four hours");
        await browse.Refresh(catalog,launch.AddHours(4),default);
        Check(calls==8 && browse.Status(browse.Calendar.Home)==(false,true,launch) && browse.Spotlight[0].Id=="tt1",
            "Four-hour refresh preserves content and timestamp on errors");
        response = "new";
        var retry = launch.AddHours(4).AddSeconds(2);
        await browse.Refresh(catalog,retry,default);
        Check(calls==8,"Failure retry cooldown");
        await browse.Refresh(catalog,retry,default,true);
        Check(calls==12 && browse.Status(browse.Calendar.Home)==(false,false,retry) && browse.Spotlight[0].Id=="tt200",
            "Manual refresh bypasses age and replaces stale content");
        Check(BrowseState.Age(retry,retry.AddMinutes(12))=="Updated 12 min ago","Visible relative age");

        bool fail = false;
        using var sparse = new Network(new Handler(req =>
        {
            var path = req.RequestUri!.AbsolutePath;
            if (fail && path.Contains("skip=")) return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);
            if (fail) return MockTorBox.Json(new { metas=new[] { new {id="tt5",name="Replacement",year=2024,genres=new[]{"Drama"}} },hasMore=true });
            var a = new {id="tt3",name="A",year=2024,genre=new[]{"Drama"}};
            return path switch
            {
                "/catalog/movie/year/genre=2024.json" => MockTorBox.Json(new { metas = new[] {
                    new {id="tt1",name="Comedy",year=2024,genre=new[]{"Comedy"}},new {id="tt2",name="Earlier",year=2023,genre=new[]{"Drama"}}
                },hasMore=true }),
                "/catalog/movie/year/genre=2024&skip=2.json" => MockTorBox.Json(new { metas = new[]{a,a},hasMore=true }),
                "/catalog/movie/year/genre=2024&skip=4.json" => MockTorBox.Json(new { metas = new[]{a,new {id="tt4",name="B",year=2024,genre=new[]{"Drama"}}},hasMore=false }),
                _ => throw new UserError("Cursor does not match source rows")
            };
        }));
        var list = new CatalogListing(new(Kind.Movie,Genre:"Drama",Year:2024));
        var pages = new Catalog(sparse);
        await list.Load(pages,launch,default);
        Check(list.Page.Films.Single().Name=="A" && list.Page.Count==4 && list.Page.HasMore,"Keep looking after empty filtered page");
        await list.Load(pages,launch,default,true);
        Check(list.Page.Films.Select(f => f.Name).SequenceEqual(["A","B"]) && list.Page.Count==6 && !list.Page.HasMore,
            "Paginate using raw counts and deduplicate");
        await list.Load(pages,launch,default);
        Check(list.Page.Count==6 && list.Error==null,"Refresh previous depth");
        fail = true;
        await list.Load(pages,launch.AddMinutes(1),default);
        Check(list.Page.Count==6 && list.Page.Films.First().Name=="A" && list.Error!=null && list.LastSuccess==launch,
            "Failure on a later page keeps previous results and last success");
    }

    private static void LocalPlayback(string folder)
    {
        Directory.CreateDirectory(folder);
        var store=new LibraryStore(folder);
        var library=new Library { Folder=folder };
        Movie Import(string file,Selection? selection=null)
        {
            var path=Path.Combine(folder,file);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllBytes(path,[1]);
            return library.Import(path,selection);
        }
        var show=new Film("tt111",Kind.Series,"Night Shift");
        var ten=Import("Night.Shift.S18E10.mkv");
        var two=Import("Night Shift/Season 18/E02.mp4");
        var one=Import("unlabeled.mkv",new(show,new(18,1,"Pilot")));
        Check(one.Matches("pIlOt") && one.Matches("s18e01") && one.Matches("unlabeled") && !one.Matches("s18e02"),
            "Local search includes episode titles, codes, and filenames");
        Check(ten.Matches("night shift"),"Local search finds a normalized import");
        var paused=new Movie { Path=one.Path, Position=45 };
        var watched=new Movie { Path=two.Path, Finished=true };
        Check(MediaSort.Relevance.Videos([watched,ten,paused]).SequenceEqual([paused,ten,watched]),"Resume matches appear first in local search");
        var other=Import("Night_Shift.3x05.mkv");
        var special=Import("Night Shift Season 0 Episode 2.mp4");
        var movie=Import("Night.Shift.S18E01.mp4",new(new Film("tt222",Kind.Movie,"Night Shift")));
        var clip=Import("My.video.640x480.mov");
        var unknown=Import("Downloads/S01E01.mp4");
        var missing=Import("Night.Shift.S18E02.duplicate.mkv");
        File.Delete(missing.Path);
        var entries=LocalLibrary.Group(library.Movies);
        Check(entries.Length == 4 && entries.Count(e => e.IsShow) == 1,"Keep movies, ordinary clips and ambiguous imports separate");
        var series=entries.Single(e => e.IsShow);
        Check(series.Film == show && series.Seasons.Select(s => s.Number).SequenceEqual([3,18,0]),"Recognize episode tags and season folders, specials last");
        var season=series.Seasons[1];
        Check(season.Count == 3 && season.Episodes.Length == 4 && season.Episodes[0].Label.Contains("Pilot"),"Preserve duplicate files and episode titles");
        Check(season.Playlist().SequenceEqual([one,two,ten]),"Numeric order with a missing duplicate");
        Check(season.Playlist(season.Episodes.First(e => e.Movie == two)).SequenceEqual([two,ten]),"Play from a specific episode");
        Check(!LocalLibrary.Identify(movie).HasValue && !LocalLibrary.Identify(clip).HasValue && !LocalLibrary.Identify(unknown).HasValue,"Protect standalone titles");
        Check(library.AddToQueue(movie) && !library.AddToQueue(movie),"No duplicates in queue");
        library.AddToQueue(ten);
        library.AddToQueue(other);
        library.QueueSeason(season);
        library.QueueSeason(season);
        Check(library.QueuedMovies().SequenceEqual([movie,one,two,ten,other]),"Fill a partially queued season in place");
        two.Position=34;
        library.PlayQueue.AddRange([Guid.NewGuid(),two.Id]);
        store.Save(library);
        var restored=store.Load();
        Check(restored.PlayQueue.Count == 5 && restored.QueuedMovies()[2].Resume && restored.QueuedMovies()[2].Id == two.Id,"Persist queue and resume, drop stale references");
        Check(library.StartQueue(season.Playlist()) == one && library.PlayQueue.Count == 3,"Play replaces existing queue");
        Check(library.AdvanceQueue(movie) == null && library.PlayQueue.Count == 3,"Ignore stale completion");
        Check(library.AdvanceQueue(one) == two && library.PlayQueue.Count == 2,"Advance on completion");
        Check(library.AdvanceQueue(one) == null && library.PlayQueue.Count == 2,"No double advance");
        library.QueueSeason(season);
        Check(library.AdvanceQueue(one,ten) == ten && library.PlayQueue.Count == 1,"Jump to a later episode");
        Check(library.AdvanceQueue(ten) == null && library.PlayQueue.Count == 0,"Stop at the end of a season");
        library.AddToQueue(other);
        Check(library.StartQueue([missing]) == null && library.PlayQueue.Single() == other.Id,"An unavailable season preserves the queue");
        Check(library.StartQueue([missing,one,missing,two]) == one && library.AdvanceQueue(one) == two,"Skip missing files before and during playback");
        library.Remove(two);
        Check(library.PlayQueue.Count == 0 && File.Exists(two.Path),"Removing a video removes its queue entry and leaves the file");
        var remake=new Film("tt333",Kind.Series,show.Name);
        Import("remake.mp4",new(remake,new(2,4)));
        Check(LocalLibrary.Group(library.Movies).Count(e => e.IsShow) == 3,"Ambiguous names keep the two catalog series and imports separate");
        File.WriteAllText(store.FilePath,JsonSerializer.Serialize(new { Folder=folder, Movies=new[] {new { Path=one.Path, Position=20 }} }));
        var old=store.Load();
        Check(old.PlayQueue.Count == 0 && old.Movies.Single().Resume && old.Movies[0].Id != Guid.Empty,"Libraries from before 1.2 keep progress with an empty queue");
    }

    private static async Task SortingAndRemoval(string folder)
    {
        Directory.CreateDirectory(folder);
        using var network=new Network(new Handler(_ => MockTorBox.Json(new { metas = new[] {
            new { id="tt1", name="Part 10", releaseInfo="2024", released="2024-10-01T00:00:00.000Z", imdbRating="9.8" }
        }})));
        var store=new LibraryStore(folder);
        var session=new Session(network,store,new Memory());
        var state=session.Library;
        var late=(await session.Catalog.Browse(Kind.Movie)).Single();
        var early=new Film("tt2",Kind.Movie,"part 2","2024","10",Released:Film.ReleaseDay("2024-02-29"));
        var unknown=new Film("tt3",Kind.Archive,"Alpha","N/A","0");
        var series=new Film("tt4",Kind.Series,"Series","1998–2026","—");
        Film[] all=[late,unknown,series,early];
        Check(late.Released == new DateOnly(2024,10,1) && early.Released != null && Film.ReleaseDay("2023-02-29")==null,"Read the actual release day, reject invalid dates");
        Check(MediaSort.Newest.Titles(all[..3]).SequenceEqual([late,series,unknown]),"Sort first page by premiere");
        Check(MediaSort.Newest.Titles(all).SequenceEqual([late,early,series,unknown]),"Merge later pages by date");
        Check(MediaSort.Oldest.Titles(all).SequenceEqual([series,early,late,unknown]),"Unknown dates last both directions");
        Check(MediaSort.Title.Titles(all).SequenceEqual([unknown,early,late,series]),"Natural title order");
        Check(MediaSort.ReverseTitle.Titles(all).SequenceEqual([series,late,early,unknown]),"Reverse natural title order");
        Check(MediaSort.Rating.Titles(all).SequenceEqual([early,late,unknown,series]),"Numeric ratings, missing last");
        Check(MediaSort.Popular.Titles(all).SequenceEqual(all) && MediaSort.Relevance.Titles(all).SequenceEqual(all),"Keep provider order");
        state.SortOrders["Movies"]="Newest";
        state.SortOrders["Watchlist"]="Title";
        state.SortOrders["Library"]="Size";
        state.SortOrders["Search"]="Size";
        state.Watchlist.AddRange(all);
        store.Save(state);
        var restored=store.Load();
        Check(restored.OrderFor(SortSection.Movies)==MediaSort.Newest && restored.OrderFor(SortSection.Shows)==MediaSort.Popular &&
            restored.OrderFor(SortSection.Library)==MediaSort.Size && restored.OrderFor(SortSection.Watchlist)==MediaSort.Title &&
            restored.OrderFor(SortSection.Search)==MediaSort.Relevance,"Persist independent choices and reject unrelated orders");
        Check(restored.Watchlist[0].Released==late.Released,"Watchlist stores exact release day without reordering");

        Movie Import(string name,Selection? selection=null)
        {
            var path=Path.Combine(folder,name);
            File.WriteAllText(path,"video");
            return state.Import(path,selection);
        }
        var film=Import("Film.1920x1080.mp4");
        var ten=Import("Ten.mkv",new(series,new(1,10)));
        var two=Import("Two.mkv",new(series,new(1,2)));
        var last=Import("Late (2021).mkv");
        var first=Import("Early.1997.1080p.mp4");
        var entries=LocalLibrary.Group(state.Movies);
        Check(MediaSort.Newest.Entries(entries).Select(e => e.Name).SequenceEqual(["Late (2021)","Series","Early.1997.1080p","Film.1920x1080"]),"Filename year and show grouping");
        Check(MediaSort.Oldest.Entries(entries).First().Movies[0]==first && MediaSort.Size.Entries(entries).First().IsShow,"Earliest release and combined season size");
        state.QueueSeason(entries.Single(e => e.IsShow).Seasons[0]);
        two.Position=42;
        Check(state.QueuedMovies().SequenceEqual([two,ten]),"Sorting leaves season playback in order");
        var target=new LibraryRemoval(two);
        var subtitle=Path.ChangeExtension(two.Path,"srt");
        File.WriteAllText(subtitle,"subtitle");
        Check(target.CanRecycle,"Confirm a video before recycling");
        try { session.RemoveFromLibrary(target,_ => throw new OperationCanceledException()); throw new UserError("Unexpected recycle"); }
        catch (OperationCanceledException) {}
        try { session.RemoveFromLibrary(target,_ => throw new UnauthorizedAccessException()); throw new UserError("Unexpected recycle"); }
        catch (UnauthorizedAccessException) {}
        Check(store.Load().QueuedMovies().First().Position == 42 && File.Exists(two.Path),"Cancellation and errors keep the entry and queue");
        var bin=Path.Combine(folder,"in-bin");
        Check(session.RemoveFromLibrary(target,path => File.Move(path,bin)) && !File.Exists(two.Path) && File.Exists(bin),"Recycle one confirmed video");
        Check(store.Load().PlayQueue.SequenceEqual([ten.Id]) && File.Exists(subtitle) && File.Exists(ten.Path),"Keep subtitle and sibling episode");
        Check(!session.RemoveFromLibrary(target,_ => throw new Exception("Stale selection")),"Ignore stale confirmation");
        Check(session.RemoveFromLibrary(new(ten)) && File.Exists(ten.Path) && store.Load().PlayQueue.Count == 0,"Library-only leaves file on PC");
        var replaced=new LibraryRemoval(last);
        File.WriteAllText(last.Path,"replacement");
        await Throws(() => Task.FromResult(session.RemoveFromLibrary(replaced,_ => throw new Exception("Recycled replacement"))),"Changed video");
        Check(state.Movies.Contains(last) && File.Exists(last.Path),"Keep replacement and library entry");
        File.Delete(last.Path);
        Check(!new LibraryRemoval(last).CanRecycle,"Do not recycle a missing file");
        Directory.CreateDirectory(last.Path);
        Check(!new LibraryRemoval(last).CanRecycle && session.RemoveFromLibrary(new(last)) && Directory.Exists(last.Path),"Never delete directories");
        File.Delete(store.FilePath);
        Directory.CreateDirectory(store.FilePath);
        Check(!session.RemoveFromLibrary(new(film),_ => throw new Exception("Unsaved recycle")) && File.Exists(film.Path),"Save failure prevents recycling");
        Check(!session.RemoveFromLibrary(new(film)) && state.Movies.Contains(film),"Undo library-only removal on save failure");
    }

    private static async Task GroupRemoval(string folder)
    {
        Directory.CreateDirectory(folder);
        using var network=new Network(new Handler(_ => throw new Exception("Local removal contacted a service")));
        var store=new LibraryStore(folder);
        var session=new Session(network,store,new Memory());
        var library=session.Library;
        var series=new Film("tt1",Kind.Series,"Test Pattern");
        Movie Import(string name,Selection? selection=null)
        {
            var path=Path.Combine(folder,name);
            File.WriteAllText(path,"video");
            return library.Import(path,selection);
        }
        LocalEntry Show() => LocalLibrary.Group(library.Movies).Single(s => s.Id == series.Key);
        var first=Import("renamed.mkv",new(series,new(1,1)));
        var copy=Import("Test.Pattern.S01E01.mp4");
        var second=Import("Test.Pattern.S01E02.mp4");
        var other=Import("other.mkv",new(series,new(2,1)));
        var special=Import("special.mkv",new(series,new(0,1)));
        var film=Import("film.mp4");
        library.Watchlist.Add(series);
        library.PlayQueue.AddRange([second.Id,other.Id,copy.Id,film.Id,first.Id]);
        var show=Show();
        var season=new LibraryRemoval(show,show.Seasons[0]);
        Check(season.Movies.Count == 3 && season.Detail.Contains("Season 1") && season.Detail.Contains("3 videos (including extra copies)"),"Confirm every copy of one season");
        var later=Import("later.mp4",new(series,new(1,3)));
        Check(session.RemoveFromLibrary(season) && season.Movies.All(m => File.Exists(m.Path)),"Remove season only, keep files");
        var saved=store.Load();
        Check(saved.Movies.Select(m => m.Id).SequenceEqual([later.Id,film.Id,special.Id,other.Id]) &&
            saved.PlayQueue.SequenceEqual([other.Id,film.Id]) && saved.Watchlist.Single().Id == series.Id,"Persist the remaining seasons, later download, queue order and watchlist");
        Check(!session.RemoveFromLibrary(season,_ => throw new Exception("Stale confirmation")),"Do not replay a season confirmation");

        var namesake=Import("different.mp4",new(series with { Id="tt2" },new(2,1)));
        var subtitle=Path.ChangeExtension(other.Path,"srt");
        File.WriteAllText(subtitle,"captions");
        var all=new LibraryRemoval(Show());
        Check(all.Movies.Count == 3 && all.Detail.Contains("2 seasons + Specials"),"All seasons includes specials and excludes a namesake");
        File.WriteAllText(special.Path,"replacement");
        await Throws(() => Task.FromResult(session.RemoveFromLibrary(all,_ => throw new Exception("Started moving before verification"))),"Preflight later files");
        Check(library.Movies.Count == 5 && all.Movies.All(m => File.Exists(m.Path)),"Changed file prevents the entire move");

        File.Delete(special.Path);
        var mixed=new LibraryRemoval(Show());
        Check(mixed.VerifiedCount == 2 && mixed.CanRecycle,"Count verifiable files before confirmation");
        File.WriteAllText(special.Path,"other");
        Check(session.RemoveFromLibrary(mixed,path => File.Move(path,path+".bin")),"Move only the confirmed files");
        saved=store.Load();
        Check(saved.Movies.Select(m => m.Id).SequenceEqual([namesake.Id,film.Id]) && saved.PlayQueue.SequenceEqual([film.Id]) &&
            File.Exists(namesake.Path) && File.Exists(subtitle) && File.Exists(special.Path) &&
            !File.Exists(other.Path) && !File.Exists(later.Path),"Preserve unrelated videos, new files and subtitles");

        var videos=Enumerable.Range(1,3).Select(n => Import($"more-{n}.mp4",new(series,new(3,n)))).ToArray();
        videos[1].Position=42;
        library.PlayQueue.AddRange(videos.Select(m => m.Id));
        string? notice=null;
        session.Notification += text => notice=text;
        Check(!session.RemoveFromLibrary(new(Show()),path => {
            if (path == videos[1].Path) throw new OperationCanceledException();
            File.Move(path,path+".bin");
        }) && notice?.Contains("1 of 3") == true,"Report partial recycle on system cancellation");
        saved=store.Load();
        Check(!File.Exists(videos[0].Path) && File.Exists(videos[1].Path) && File.Exists(videos[2].Path) &&
            saved.Movies.Count == 4 && saved.PlayQueue.SequenceEqual([film.Id,videos[1].Id,videos[2].Id]) &&
            saved.Movies.Single(m => m.Id == videos[1].Id).Position==42,"Keep unprocessed episodes, progress and queue");
        var remaining=new LibraryRemoval(Show());
        var original=library.Movies.ToArray();
        File.Delete(store.FilePath);
        Directory.CreateDirectory(store.FilePath);
        Check(!session.RemoveFromLibrary(remaining,_ => throw new Exception("Unwritable library")),"No moves if library cannot save");
        Check(!session.RemoveFromLibrary(remaining) && library.Movies.SequenceEqual(original) &&
            library.PlayQueue.SequenceEqual(saved.PlayQueue),"Restore every library entry and queue position on save failure");
    }

    private static async Task Input()
    {
        Check(Source.Parse(MockTorBox.Hash).Type == SourceType.Magnet,"Raw hash");
        Check(Source.Parse("magnet:?xt=urn%3Abtih%3A"+MockTorBox.Hash).Hash == MockTorBox.Hash,"Magnet hash");
        Check(Source.Parse("https://server.org/movie.torrent?a=b").Type == SourceType.Torrent,"Torrent URL");
        Check(Source.Parse("http://example.org/video.mp4").Type == SourceType.Web,"Web link");
        Check(Source.Parse("https://archive.org/file.mp4").PublicVideo,"Public link");
        Check(!Source.Parse("https://archive.org/file.mp4?token=x").PublicVideo,"Query cannot be saved");
        foreach (var bad in new[] { "magnet:?xt=bad","file:///C:/video.mp4","https://user@site.org/a","javascript:alert(1)","http://test.org/a.torrent", "magnet:?xt=urn:btih:"+MockTorBox.Hash+"\nBAD" })
            await Throws(() => Task.FromResult(Source.Parse(bad)),"Malformed input");
        foreach (var privateText in new[] { "magnet:?abc","http://x.org/?key=x","file:/a","/Users/test/Movie","C:\\Movie","\\\\server\\file",MockTorBox.Hash,"~/movie" })
            Check(!Source.IsSearch(privateText),"Blocked search");
        Check(Source.IsSearch("Dune: Part Two"),"Title with punctuation");
        Check(Media.Clean(@"C:\folder\CON.mkv") == "_CON.mkv","Reserved names");
        Check(Media.Clean("../../.a:b?.mp4") == "a_b_.mp4","Path and alternate stream");
        Check(Media.Clean("x\u202egpj.mkv") == "x_gpj.mkv","Bidi controls");
        Check(Media.Clean(new string('a',500)+".mp4").EndsWith(".mp4"),"Extension survives truncation");
        Check(Episode.Parse("Extras/S01E02/TV_2x03_720p.mp4")?.Code == "S02E03","Leaf-first episode");
        Check(Episode.Parse("1920x1080.mkv") == null,"Resolution is not an episode");
        Check(Format.Time(3723) == "1:02:03" && Format.Time(125) == "2:05","Duration");
        foreach (var domain in new[] { "torbox.app","tb-cdn.cx","tb-cdn.io","tb-cdn.pw","tb-cdn.sh","tb-cdn.st","tb-cdn.to","tb-cdn.earth" })
            Check(Links.Signed("http://a."+domain+":80/"+Token+"?key=1%2B2").AbsoluteUri == "https://a."+domain+"/"+Token+"?key=1%2B2","Approved CDN upgrade");
        foreach (var url in new[] { "https://badtorbox.app/a","https://tb-cdn.io.evil.org/","https://root:pass@tb-cdn.sh/file",
            "https://api.torbox.app:444/file","https://torbox.app/file#token","https://-bad.torbox.app","https://x..tb-cdn.earth/",
            "https://127.0.0.1/a","https://other.invalid/a","ftp://torbox.app/a","https://torbox.app\\@evil.org", "https://torbox.app./file" })
            await Throws(() => Task.FromResult(Links.Signed(url)),"Untrusted signed location");
    }

    private static async Task Cloud(string folder)
    {
        var fixture = new MockTorBox();
        using var network=new Network(fixture);
        var api=new TorBox(network);
        var grant=await api.Start(default);
        Check(await api.Redeem(grant,default) == Token && grant.Code=="ABCDEF","Device sign-in");
        Check((await api.Verify(Token,default)).Id == 55,"Account");
        Check((await api.Add(Source.Parse(MockTorBox.Hash),Token,default)).Number == 42,"Magnet create");
        Check((await api.Add(Source.Parse("https://example.org/download?key=secret"),Token,default)).Number == 43,"Web create");
        var file=Path.Combine(folder,"test.torrent");
        File.WriteAllText(file,"d4:infod4:name5:videoee");
        await api.Add(Source.File(file),Token,default);
        await api.Add(Source.Parse("https://webtorrent.io/torrents/sintel.torrent"),Token,default);
        File.WriteAllText(file,"<html>403</html>");
        await Throws(() => api.Add(Source.File(file),Token,default),"Invalid torrent");
        Check(fixture.MagnetAdds==1 && fixture.WebAdds==1 && fixture.FileAdds==2,"Correct upload route");
        Check((await api.Cached([MockTorBox.Hash],Token,default)).Contains(MockTorBox.Hash),"Cache hit");
        var item=(await api.Page(CloudKind.Torrent,0,Token,default)).Single();
        Check(item.Ready && item.Files.Count(f => f.Savable) == 4,"Safe file list");
        Check(item.Match(new()) == null,"Pack requires selection");
        Check(item.Match(new(Episode:new(1,2)))?.Id == 2,"Select intended episode");
        Check(item.Match(new(Episode:new(4,5))) == null,"Never choose wrong episode");
        Check((item with { Restricted=true }).Match(new(Episode:new(1,2))) == null,"Restricted item");
        var web=(await api.Page(CloudKind.Web,0,Token,default)).Single();
        Check(web.Match(new())?.Id == 0,"File id zero");
        Check(Links.TorBox(await api.Link(new(55,web.Id,0),Token,default)),"Web direct link");
        Check(fixture.Errors.IsEmpty,"API validation");
        fixture.Limit=3;
        await Throws(() => api.Verify(Token,default),"Rate limited");
        var calls=fixture.ApiCalls;
        await Throws(() => api.Verify(Token,default),"Rate limit backoff");
        Check(fixture.ApiCalls==calls,"No requests during backoff");
        int redirects=0;
        using var blocked=new Network(new Handler(_ => { redirects++; return MockTorBox.Redirect("https://torbox.app/a"); }));
        await Throws(() => new TorBox(blocked).Verify(Token,default),"API redirect");
        Check(redirects==1,"Authorization never redirected");
    }

    private static async Task TransferChecks(string folder)
    {
        var fixture=new MockTorBox();
        using var network=new Network(fixture);
        var downloader=new Downloader(network);
        var api=new TorBox(network);
        var origin=new RemoteFile(55,new(CloudKind.Torrent,42),2);
        var link=await api.Link(origin,Token,default);
        var t=new Transfer { Folder=folder,Filename="Movie.mp4",Origin=origin,Size=fixture.Video.Length };
        File.WriteAllBytes(t.Partial,fixture.Video[..3040]);
        await downloader.Check(link,t.Size,default);
        Check(fixture.Checks==1 && new FileInfo(t.Partial).Length == 3040,"One-byte check preserves partial");
        var original=Path.Combine(folder,t.Filename);
        File.WriteAllText(original,"existing");
        var saved=await downloader.Save(link,t,null,default);
        Check(File.ReadAllText(original) == "existing" && saved != original,"Never overwrite a prior video");
        Check(File.ReadAllBytes(saved).SequenceEqual(fixture.Video) && fixture.ResumeOffset==3040,"Byte-range resume");
        await Throws(() => downloader.Check(link,t.Size+1,default),"Link size mismatch");
        Check(fixture.Errors.IsEmpty,"No token or cookie forwarding");
        foreach (var next in new[] { "https://untrusted.example/file","http://tb-cdn.io/a","https://fake-tb-cdn.io/" })
        {
            int count=0;
            using var invalid=new Network(new Handler(_ => { count++; return MockTorBox.Redirect(next); }));
            await Throws(() => new Downloader(invalid).Check(link,t.Size,default),"Bad redirect");
            Check(count==1,"Bad redirect stopped at origin");
        }
        using var html=new Network(new Handler(_ => new(HttpStatusCode.OK) { Content=new StringContent("<html/>",System.Text.Encoding.UTF8,"text/html") }));
        await Throws(() => new Downloader(html).Save(link,t,null,default),"HTML payload");
        using var badRange=new Network(new Handler(_ =>
        {
            var content=new ByteArrayContent([1,2,3]); content.Headers.ContentRange=new(1,3,4);
            return new(HttpStatusCode.PartialContent) { Content=content };
        }));
        await Throws(() => new Downloader(badRange).Check(link,4,default),"Wrong check range");
        await Throws(() => new Downloader(badRange).Save(link,t,null,default),"Wrong resume range");
        using var restart=new Network(new Handler(_ => new(HttpStatusCode.OK) { Content=new ByteArrayContent(fixture.Video) }));
        File.WriteAllText(t.Partial,"old data");
        Check(File.ReadAllBytes(await new Downloader(restart).Save(link,t,null,default)).SequenceEqual(fixture.Video),"Server ignored range");
    }

    private static async Task Security(string folder)
    {
        var store = new LibraryStore(folder);
        store.Save(new Library { Folder=folder, Watchlist=[Film.Spotlight[0]] });
        var fixture = new MockTorBox { DelayMs=3 };
        using var network = new Network(fixture);
        var memory = new Memory();
        var session = new Session(network,store,memory);
        await session.Connect(Token,default,remember:false);
        await Until(() => !session.Refreshing,"Session-only refresh");
        Check(session.Account != null && !session.Remembered && memory.Saves==0,"Session-only sign-in");
        memory.FailSave=true;
        await Throws(() => { session.SetRemembered(true); return Task.CompletedTask; },"DPAPI save failed");
        Check(!session.Remembered && memory.Value==null,"No unprotected fallback after failure");
        memory.FailSave=false;
        session.SetRemembered(true);
        Check(session.Remembered && memory.Value==Token,"Remember an active session");
        memory.FailRemoval=true;
        await Throws(() => { session.SetRemembered(false); return Task.CompletedTask; },"Saved credential inaccessible");
        await Throws(() => { session.Disconnect(); return Task.CompletedTask; },"Disconnect reports failure");
        await Throws(() => session.Connect(MockTorBox.Other,default,remember:false),"Failed removal prevents account replacement");
        Check(session.Account?.Id==55 && session.Remembered && memory.Value==Token,"Saved state remains consistent");
        memory.FailRemoval=false;
        session.SetRemembered(false);
        Check(session.Account?.Id==55 && memory.Value==null && !session.Remembered,"Forget now without ending current session");
        await session.Shutdown();
        Check(session.Account==null && !File.ReadAllText(store.FilePath).Contains(Token),"Shutdown releases session");
        var next=new Session(network,store,memory);
        await next.Start();
        Check(next.Account==null && !next.Remembered,"Session-only relaunch");
        await next.Shutdown();

        const string url="https://edge.tb-cdn.io/" + Token + "/Film.mkv?sig=private";
        using var echo = new Network(new Handler(r => r.RequestUri?.AbsolutePath.EndsWith("/me")==true
            ? MockTorBox.Ok(new { id=55, email=Token }) : MockTorBox.Ok(new[] {
                new { id=42, name=url, download_state=Token, created_at="token=private",
                    files=new[] { new { id=1, name=url, size=10 }, new { id=2, name=Token+".mp4", size=8 } } } })));
        var service = new TorBox(echo);
        var item = (await service.Page(CloudKind.Web,0,Token,default)).Single();
        Check(item.Name=="Web 42" && item.State=="Preparing" && item.Created=="" &&
            item.Files.Select(x => x.Filename).SequenceEqual(["File 1.mkv","File 2.mp4"]),"Cloud metadata redacts links and keys");
        Check((await service.Verify(Token,default)).Email=="","Account metadata cannot echo key");
        foreach (var input in new[] { Token,Uri.EscapeDataString(url),"token=private","Bearer hello",Guid.NewGuid().ToString() })
            Check(!Source.IsSearch(input,Token),"Credential-like input excluded from title search");
        Check(new BoxError(400,Token).Code=="" && !new BoxError(400,Token).Message.Contains(Token),"Unexpected provider codes stay private");

        var preferences=new AppLock(folder,_ => Task.FromResult(false));
        await Throws(() => preferences.SetEnabled(true,default),"Enable requires verification");
        Check(!preferences.Enabled,"No lock on cancelled setup");
        var preference=new Preference();
        var setup=new AppLock(folder,_ => Task.FromResult(true),preference);
        await setup.SetEnabled(true,default);
        Check(setup.Enabled && !setup.Locked && preference.Enabled,"Lock on next launch");
        File.Delete(Path.Combine(folder,"AppLock"));
        Check(new AppLock(folder,null,preference).Locked,"Per-user lock survives missing local file");
        File.WriteAllText(Path.Combine(folder,"AppLock"),"1");
        memory = new Memory { Value=Token };
        var decisions=new Queue<bool>([false,true,false,true]);
        var locked=new Session(network,store,memory,_ => Task.FromResult(decisions.Dequeue()),preference);
        var initial=File.ReadAllBytes(store.FilePath);
        int calls=fixture.ApiCalls;
        await locked.Start();
        await Throws(() => locked.Connect(Token,default,remember:true),"Sign-in while locked");
        await Throws(() => locked.Lock.SetEnabled(false,default),"Cannot change lock while locked");
        await Throws(() => locked.Unlock(default),"Hello cancelled");
        locked.Save();
        locked.Disconnect();
        Check(locked.Lock.Locked && locked.Library.Watchlist.Count==0 && memory.Reads==0 &&
            memory.Value==Token && fixture.ApiCalls==calls && initial.SequenceEqual(File.ReadAllBytes(store.FilePath)),
            "Lock prevents data access, credential reads, network calls and writes");
        var unavailable=new Session(network,store,memory);
        await Throws(() => unavailable.Unlock(default),"No verification provider fails closed");
        var cancelled=new Session(network,store,memory,_ => Task.FromResult(true));
        try { await cancelled.Unlock(new CancellationToken(true)); throw new UserError("Cancelled unlock succeeded"); }
        catch (OperationCanceledException) { }
        Check(cancelled.Lock.Locked && memory.Reads==0,"Cancelled task cannot unlock");
        await locked.Unlock(default);
        Check(!locked.Lock.Locked && locked.Library.Watchlist.Count==1,"Library available only after Hello");
        await locked.Start();
        await Until(() => !locked.Refreshing,"Restored account refresh");
        Check(locked.Account?.Id==55 && locked.Remembered && memory.Reads==1 && memory.Saves==0,"Restoring after unlock");
        await Throws(() => locked.Lock.SetEnabled(false,default),"Disable requires verification");
        Check(locked.Lock.Enabled,"Failed disable keeps protection");
        await locked.Lock.SetEnabled(false,default);
        Check(!new AppLock(folder,null,preference).Locked && !preference.Enabled,"Verified disable persists");
        await locked.Shutdown();
        memory.FailLoad=true;
        var unreadable=new Session(network,store,memory);
        await unreadable.Start();
        Check(unreadable.Remembered && unreadable.Account==null && unreadable.AccountIssue != null &&
            !unreadable.AccountIssue.Contains(Token),"Unreadable login can be removed, errors redacted");
        unreadable.Disconnect();
        Check(memory.Value==null && !unreadable.Remembered,"Remove inaccessible login");
        await unreadable.Shutdown();
    }

    private static async Task SeasonChecks(string folder)
    {
        var store = new LibraryStore(folder);
        store.Save(new Library { Folder=folder });
        var stub = new SeasonFixture { DelayMs=10 };
        using var network = new Network(stub);
        var session = new Session(network,store,new Memory());
        await session.Connect(Token,default,remember:true);
        await Until(() => !session.Refreshing,"Initial season refresh");
        var detail = await session.Catalog.Details(new Film("tt123",Kind.Series,"Fixture"),default);
        var season = new Season(detail,1);
        Check(season.Episodes.Length==6 && season.Episodes.All(e => e.Season==1),"Only one season");
        var first = new Selection(season.Title,season.Episodes[0],"First.mp4");
        var second = new Selection(season.Title,season.Episodes[1],"Second.mp4");
        var pack = new CloudItem(new(CloudKind.Torrent,1),"Unlabelled",true,[new(1,"First.mp4",45)]);
        Check(pack.Match(first,[first,second])?.Id == 1 && pack.Match(second,[first,second]) == null &&
            pack.Match(first,[first,second with { Filename="FIRST.MP4" }]) == null,"Require unambiguous episode filenames");
        session.Library.Transfers.Add(new Transfer { Origin=new(55,new(CloudKind.Torrent,90),0),Filename="Fifth.mp4",
            Folder=folder,Selection=new(season.Title,new(1,5)),Phase=Phase.Paused });
        var scan = await session.ScanSeason(season,default,_ => {});
        Check(stub.Lookups.Order().SequenceEqual(new[] { "tt123:1:1","tt123:1:2","tt123:1:3","tt123:1:4","tt123:1:6" }),
            "Skip existing and other seasons");
        Check(stub.Peak is > 1 and <= 4,"Bounded parallel lookups");
        var plan = scan.Plan("1080p");
        Check(scan.Available("1080p",true)==2 && scan.Available("1080p",false)==3,"Per-quality episode counts");
        var ids=season.Episodes.Select(e => e.Code).ToHashSet();
        Check(!scan.AlreadySaved && new SeasonSources(season,0,ids,[],[]).AlreadySaved,"Complete seasons are distinguished from partial ones");
        Check(!new SeasonSources(season,0,[.. ids.Skip(1),"S02E01"],[],[]).AlreadySaved,"Other seasons do not count toward completion");
        Check(plan.CachedOnly && plan.Count==2 && plan.Groups(ids,[]).Count==1,"One create per cached pack");
        Check(plan.Rows.Select(r => r.Status).SequenceEqual(new[] { SeasonStatus.Cached, SeasonStatus.Cached,
            SeasonStatus.NotCached,SeasonStatus.Failed,SeasonStatus.Existing,SeasonStatus.Unavailable }),"Report missing episodes");
        Check(scan.Plan("720p").Count==1 && scan.Plan("4K").Count==0,"Exact quality, no fallback");
        var mixed = scan.Plan("1080p",cachedOnly:false);
        Check(mixed.Count==3 && mixed.Groups(ids,[]).Count==2 && mixed.Rows[1].Status==SeasonStatus.Cached &&
              mixed.Rows[2].Status==SeasonStatus.Uncached,"Prefer cache even with opt-in");
        Check(stub.Creates.IsEmpty,"Preview is read-only");
        stub.Expired=true;
        await Throws(() => session.AddSeason(plan,true,_ => {}),"Expired cache rejected");
        Check(stub.Creates.Count==2 && stub.Creates.Last().Contains(SeasonFixture.Single) &&
            stub.Creates.All(form => form.Contains("add_only_if_cached") && form.Contains("true") &&
                !form.Contains("as_queued") && !form.Contains(SeasonFixture.Cold)) && !session.Tracked.Any(),
            "No uncached retry or queue bypass");
        stub.Creates.Clear();
        stub.Expired=false;
        Check(await session.AddSeason(mixed,true,_ => {},() => true)==0 && stub.Creates.IsEmpty,"Stop before sending");
        Check(await session.AddSeason(plan,true,_ => {})==2,"Queue both episodes");
        await Until(() => session.Library.Movies.Count==2 && !session.Refreshing,"Both episodes copied locally");
        Check(stub.Box.MagnetAdds==1 && stub.Box.LinksIssued==2 && session.Library.Movies.Select(m => m.Selection.Episode?.Number)
              .Order().SequenceEqual(new int?[] { 1,2 }),"No extras, duplicate adds or lost episode selections");
        Check(await session.AddSeason(plan,true,_ => {})==0,"Replaying a plan skips local copies");
        Check(await session.AddSeason(mixed,false,_ => {})==1,"Only add the newly allowed episode");
        await Until(() => !session.Refreshing,"Opt-in refresh");
        Check(stub.Creates.Last().Contains(SeasonFixture.Cold) && !stub.Creates.Last().Contains("add_only_if_cached") &&
            session.Tracked.Single() is { Automatic:false,Selection.Episode.Number:3 },"Uncached requires explicit opt-in");
        Check(store.Load().Pending.Count==1 && !File.ReadAllText(store.FilePath).Contains(MockTorBox.Hash),"Persist choices without magnets");
        stub.ExistingPack=true;
        session.Library.Movies.Clear();
        await session.Refresh();
        Check(await session.AddSeason(plan,false,_ => {})==2 && stub.Creates.Count==2,"Reuse a ready pack in the connected account");
        session.StopTracking(new(CloudKind.Torrent,42));
        stub.FailCache=true;
        await Throws(() => session.ScanSeason(season,default,_ => {}),"Cache failure cannot allow uncached downloads");
        using var cancel = new CancellationTokenSource();
        cancel.Cancel();
        try { await session.ScanSeason(season,cancel.Token,_ => {}); throw new Exception("Scan was not canceled"); }
        catch (OperationCanceledException) { }
        session.Disconnect();
        await session.Connect(MockTorBox.Other,default,remember:true);
        await Throws(() => session.AddSeason(plan,true,_ => {}),"Do not submit after changing accounts");
        Check(stub.Creates.Count==2 && stub.Box.Errors.IsEmpty,"No unexpected creates or token leakage");
        await session.Shutdown();
    }

    private static async Task Cleanup(string folder)
    {
        async Task Scenario(string name, Func<Session,MockTorBox,LibraryStore,Task> run)
        {
            var path = Path.Combine(folder,name);
            var store = new LibraryStore(path);
            store.Save(new Library { Folder=path });
            var fixture = new MockTorBox();
            using var network = new Network(fixture);
            var session = new Session(network,store,new Memory());
            await session.Connect(Token,default,remember:false);
            await Until(() => session.Items.Count == 2 && !session.Refreshing,"Cleanup fixture connected");
            try
            {
                Check(!session.AutoDeleteFromTorBox,"No implicit opt-in");
                await run(session,fixture,store);
                Check(fixture.Errors.IsEmpty,"No unexpected TorBox requests");
            }
            finally { await session.Shutdown(); }
        }
        CloudItem Pack(Session s) => s.Items.Single(i => i.Id.Kind == CloudKind.Torrent);
        CloudItem Web(Session s) => s.Items.Single(i => i.Id.Kind == CloudKind.Web);
        Task Finished(Session s,CloudItem item) => Until(() => !s.HasTransfers(item.Id) && !s.Deleting(item.Id),"Finalized transfers");

        await Scenario("manual",async (s,box,store) =>
        {
            var web = Web(s);
            s.SaveFiles(web,web.Files);
            await Finished(s,web);
            Check(box.Deletes.IsEmpty && s.Library.Movies.Count == 1,"Saving alone leaves the cloud copy");
            var original = s.Account!;
            s.AutoDeleteFromTorBox = true;
            Check(store.Load().AutoDeleteUsers.SetEquals([original.Id]),"Account-specific setting persisted");
            s.Disconnect();
            await s.Connect(MockTorBox.Other,default,remember:false);
            await Until(() => !s.Refreshing,"Account switched");
            Check(!s.AutoDeleteFromTorBox,"New account does not inherit cleanup");
            s.Disconnect();
            await s.Connect(Token,default,remember:false);
            await Until(() => !s.Refreshing,"Account reconnected");
            await s.DeleteFromTorBox(web,original);
            Check(box.Deletes.IsEmpty && s.AutoDeleteFromTorBox,"Old confirmation rejected and preference restored");
            await Throws(() => s.Box.Delete(new(CloudKind.Web,-1),Token,default),"Invalid deletion ID");
            s.Library.Pending.Add(new(original.Id,web.Id,"Web",new(),false,DateTimeOffset.UtcNow));
            s.Library.Pending.Add(new(66,web.Id,"Other",new(),false,DateTimeOffset.UtcNow));
            box.DelayMs=20;
            await Task.WhenAll(s.DeleteFromTorBox(web,s.Account!),s.DeleteFromTorBox(web,s.Account!));
            Check(box.Deletes.Single() == web.Id && s.Items.Single().Id.Kind == CloudKind.Torrent,"One confirmed remote deletion");
            Check(store.Load().Pending.Single().User == 66 && File.Exists(s.Library.Movies.Single().Path),"Other tracking and local files retained");
        });

        await Scenario("retry",async (s,box,store) =>
        {
            var web = Web(s);
            s.AutoDeleteFromTorBox = true;
            box.FailFirst = box.RefuseDelete = true;
            string notice = "";
            s.Notification += value => notice = value;
            s.SaveFiles(web,web.Files);
            await Until(() => s.Jobs.Single().Phase == Phase.Failed,"Failure preserved");
            await s.DeleteFromTorBox(web,s.Account!);
            Check(box.Deletes.IsEmpty && notice.Contains("Finish or cancel"),"Failed job protected from both delete paths");
            s.Resume(s.Jobs.Single());
            await Finished(s,web);
            Check(box.Deletes.Single() == web.Id && s.Items.Contains(web) && !notice.Contains(Token) &&
                  notice.Contains("Saved locally"),"Cleanup failure is safe and redacted");
            Check(File.ReadAllBytes(store.Load().Movies.Single().Path).SequenceEqual(box.Video),"Saved bytes survive failed cleanup");
            box.RefuseDelete = false;
            await s.DeleteFromTorBox(web,s.Account!);
            Check(!s.Items.Contains(web) && box.Deletes.Count == 2,"Manual retry after automatic cleanup failed");
        });

        await Scenario("pack",async (s,box,store) =>
        {
            s.AutoDeleteFromTorBox = true;
            var pack = Pack(s);
            s.SaveFiles(pack,[pack.Files[0]]);
            await Finished(s,pack);
            Check(box.Deletes.IsEmpty,"One episode cannot remove a season");
            s.SaveFiles(pack,[pack.Files[1],pack.Files[2]]);
            var subtitle = s.Jobs.Single(t => t.Origin?.File == 3);
            s.Pause(subtitle);
            await Until(() => s.Library.Movies.Count == 2,"Both episodes saved");
            Check(box.Deletes.IsEmpty,"Waiting for selected subtitle");
            s.Resume(subtitle);
            await Finished(s,pack);
            Check(box.Deletes.Single() == pack.Id && s.Items.Single().Id == Web(s).Id,"Complete pack deleted exactly once");
            Check(store.Load().Movies.All(m => File.Exists(m.Path)) && File.Exists(Path.Combine(s.Library.Folder,subtitle.Filename)),
                "Videos and subtitles remain on disk");
        });

        await Scenario("cancel",async (s,box,_) =>
        {
            s.AutoDeleteFromTorBox = true;
            var pack = Pack(s);
            s.SaveFiles(pack,pack.Files.Take(3).ToArray());
            s.Cancel(s.Jobs.Single(t => t.Origin?.File == 3));
            await Finished(s,pack);
            Check(box.Deletes.IsEmpty && s.Library.Movies.Count == 2,"Cancelled subtitle keeps remote pack");
        });

        await Scenario("truncated",async (s,box,_) =>
        {
            s.AutoDeleteFromTorBox = true;
            var pack = Pack(s);
            s.SaveFiles(pack,[pack.Files[0]]);
            await Finished(s,pack);
            File.WriteAllText(s.Library.Movies.Single().Path,"short");
            s.SaveFiles(pack,[pack.Files[1]]);
            await Finished(s,pack);
            Check(box.Deletes.IsEmpty,"Missing bytes in an earlier episode keep remote pack");
        });

        await Scenario("incomplete",async (s,box,_) =>
        {
            s.AutoDeleteFromTorBox = true;
            var pack = Pack(s);
            box.IncompleteLookup = true;
            s.SaveFiles(pack,[pack.Files[0]]);
            await Finished(s,pack);
            Check(box.Deletes.IsEmpty && s.Library.Movies.Count == 1,"Shorter file list cannot trigger deletion");
        });

        await Scenario("optout",async (s,box,_) =>
        {
            s.AutoDeleteFromTorBox = true;
            var web = Web(s);
            box.ItemDelay = 150;
            s.SaveFiles(web,web.Files);
            await Until(() => s.Deleting(web.Id),"Checking the current file list");
            s.AutoDeleteFromTorBox = false;
            await Finished(s,web);
            Check(box.Deletes.IsEmpty,"Disabling while checking cancels cleanup");
        });

        await Scenario("library",async (s,box,store) =>
        {
            s.AutoDeleteFromTorBox = true;
            var web = Web(s);
            s.SaveFiles(web,web.Files);
            File.Delete(store.FilePath);
            Directory.CreateDirectory(store.FilePath);
            await Finished(s,web);
            Check(box.Deletes.IsEmpty && s.Library.Movies.Count == 1,"Library write failure keeps the cloud copy");
        });
    }

    private static async Task Queue(string folder)
    {
        var store=new LibraryStore(folder);
        store.Save(new Library { Folder=folder });
        var credentials=new Memory();
        var fixture=new MockTorBox { FailFirst=true, DelayMs=15 };
        using var network=new Network(fixture);
        var session=new Session(network,store,credentials);
        var film=Film.Spotlight[1];
        var release=new Release(Source.Parse(MockTorBox.Hash),"Open film collection","Test");
        await session.Connect(Token,default,remember:true);
        await Until(() => !session.Refreshing,"First refresh");
        fixture.EmptyList=true;
        await session.Add(release,new(film,new(1,2)),true);
        await Until(() => session.Jobs.Any(t => t.Phase==Phase.Failed),"Failed transfer recorded");
        var job=session.Jobs.Single();
        Check(job.Origin?.File==2 && job.Error != null && !job.Error.Contains(Token),"Only requested episode queued");
        await session.CheckLink(job,default);
        Check(job.Phase == Phase.Paused && job.Error == null && fixture.Checks == 1,"Check link clears stale error");
        session.Resume(job);
        await Until(() => session.Library.Movies.Count == 1,"Resumed job imported");
        Check(fixture.LinksIssued == 3 && session.Library.Movies.Single().Name.Contains("S01E02"),"Fresh link on every attempt");
        fixture.EmptyList=false;
        await session.Refresh();
        var item=session.Items.First(i => i.Id.Kind == CloudKind.Torrent);
        fixture.SlowFiles=true;
        session.SaveFiles(item,item.Files);
        Check(session.Jobs.Count()==3 && session.Jobs.Count(t => t.Phase==Phase.Saving)==2,"Two slots and no duplicate or unsafe file");
        await Until(() => fixture.MaxParallel == 2,"Two file transfers in progress");
        var paused=session.Jobs.First();
        session.Pause(paused);
        Check(paused.Phase==Phase.Paused,"Pause");
        var cancel=session.Jobs.Last();
        File.WriteAllText(cancel.Partial,"partial");
        session.Cancel(cancel);
        await Until(() => !File.Exists(cancel.Partial) && session.Jobs.Count()==1,"Cancel removes partial only");
        Check(File.Exists(Path.Combine(folder,"Spool S01E02.en.srt")),"Saved selected subtitles");
        Check(fixture.MaxParallel == 2,"Concurrency limit");
        session.Disconnect();
        Check(session.Account==null && credentials.Value==null && !session.Jobs.Any(),"Disconnect hides jobs");
        await session.Connect(MockTorBox.Other,default,remember:true);
        await Until(() => !session.Refreshing,"Switched account");
        Check(!session.Jobs.Any() && !session.Items.Any(),"Other account cannot access queue");
        await session.Connect(Token,default,remember:true);
        await Until(() => !session.Refreshing,"Restored account");
        Check(session.Jobs.Single().Phase==Phase.Paused,"Manual pause restored");
        session.Library.Movies[0].Position=11; session.Library.Movies[0].Duration=91;
        session.Bookmark(film);
        session.Resume(paused);
        await session.Shutdown();
        var raw=File.ReadAllText(store.FilePath);
        Check(!raw.Contains(Token) && !raw.Contains("tb-cdn") && !raw.Contains("sig="),"No secret in persisted state");
        var restored=new Session(network,store,credentials);
        Check(restored.Library.Transfers.Single().Phase==Phase.Queued && restored.Library.Movies.Single().Resume &&
            restored.Library.Watchlist.Single().Id==film.Id,"Restart restores queue, watchlist and playback");
        fixture.SlowFiles=false;
        await restored.Start();
        await Until(() => restored.Library.Movies.Count==2 && !restored.Refreshing,"Queued transfer resumes after restart");
        fixture.FailAccount=true;
        await restored.Refresh();
        Check(restored.Account==null && restored.AccountIssue!=null && !restored.AccountIssue.Contains(Token),"Expired login redacted");
        Check(fixture.Errors.IsEmpty,"Authenticated request boundaries");
        await restored.Shutdown();
        var bad=new Library { Folder=folder };
        bad.Transfers.Add(new Transfer { Folder=folder,Filename="video.mp4",PublicSource=new Uri("https://archive.org/download/video.mp4?token="+Token) });
        await Throws(() => { store.Save(bad); return Task.CompletedTask; },"Do not persist private locations");
        File.WriteAllText(store.FilePath,"{ invalid");
        Check(store.Load().Movies.Count==0 && Directory.GetFiles(folder,"Unreadable-*.json").Length==1,"Preserve damaged JSON");
    }
}
