using System.Globalization;

namespace Spool;

public enum BrowseTab { All, Releases, Aired }
public sealed record BrowseFilter(BrowseTab Tab = BrowseTab.All, string Genre = "", int? Year = null, bool LatestOnly = true);

public sealed record CatalogFeed(Kind Kind, string Query = "", string Genre = "", int? Year = null)
{
    public static IEnumerable<int> Years(Kind kind, int current)
    {
        for (int year=current; year >= (kind == Kind.Series ? 1960 : 1920); year--) yield return year;
    }

    // Cinemeta uses the genre parameter for years. Check reissues against the
    // actual premiere date and apply a combined genre filter here.
    public bool Matches(Film film)
    {
        if (Year == null) return true;
        var year = film.Released?.Year ?? (film.Year is { Length: >= 4 } &&
            int.TryParse(film.Year.AsSpan(0,4),out int value) ? value : 0);
        return year == Year && (Genre == "" || film.Genres?.Contains(Genre,StringComparer.OrdinalIgnoreCase) == true);
    }
}

public sealed record AiredEpisode(Film Show, Episode Episode, DateTimeOffset Aired)
{
    public string Key => $"{Show.Key}:{Episode.Code}";
    public string Label => $"{Episode.Code} · {Aired.ToLocalTime():MMM d}";

    public static DateTimeOffset? Timestamp(string value)
    {
        if (Film.ReleaseDay(value) is not {} day) return null;
        if (value.Length == 10) return new DateTimeOffset(day.ToDateTime(TimeOnly.MinValue,DateTimeKind.Local));
        if (value[10] != 'T') return null;
        return DateTimeOffset.TryParse(value,CultureInfo.InvariantCulture,DateTimeStyles.AssumeUniversal,out var instant)
            ? instant : null;
    }
}

public sealed record CatalogPage(Film[] Films, AiredEpisode[] Episodes, int Count, bool HasMore)
{
    public static readonly CatalogPage Empty = new([],[],0,false);

    public CatalogPage Append(CatalogPage page)
    {
        var films = Films.Concat(page.Films).DistinctBy(f => f.Key).ToArray();
        // Repeated results end pagination, but an empty filtered batch can still have more matches.
        bool repeated = page.Films.Length == page.Count && films.Length == Films.Length;
        return new(films,repeated ? Episodes : [..Episodes,..page.Episodes],Count + page.Count,
            page.HasMore && page.Count > 0 && !repeated);
    }
}

public readonly record struct DiscoveryCalendar(DateOnly Today)
{
    private DateOnly EarliestRelease => Today.AddDays(-89);

    public CatalogFeed[] Releases(Kind kind) => Today.Year == EarliestRelease.Year
        ? [new(kind,Year:Today.Year)] : [new(kind,Year:Today.Year),new(kind,Year:EarliestRelease.Year)];

    public CatalogFeed[] Feeds(Kind kind, BrowseFilter filter) => filter.Tab switch
    {
        BrowseTab.Releases => [..Releases(kind),new(kind)],
        BrowseTab.Aired => [new(Kind.Series),..Releases(Kind.Series)],
        _ => [new(kind,Genre:filter.Genre,Year:filter.Year)]
    };

    public CatalogFeed[] Home => [new(Kind.Movie),new(Kind.Series),..Releases(Kind.Movie),..Releases(Kind.Series)];

    public IEnumerable<Film> NewTitles(IEnumerable<Film> films)
    {
        var start = EarliestRelease;
        var end = Today;
        return MediaSort.Newest.Titles(films.Where(f => f.Released >= start && f.Released <= end).DistinctBy(f => f.Key));
    }

    public static IEnumerable<AiredEpisode> RecentlyAired(IEnumerable<AiredEpisode> entries, DateTimeOffset now, bool onePerShow)
    {
        var start = now.AddDays(-30);
        return entries.Where(e => e.Aired >= start && e.Aired <= now && e.Episode.Season > 0 && e.Episode.Number > 0)
            .OrderByDescending(e => e.Aired).ThenBy(e => e.Show.Name).ThenBy(e => e.Show.Key)
            .ThenBy(e => onePerShow ? -e.Episode.Season : e.Episode.Season)
            .ThenBy(e => onePerShow ? -e.Episode.Number : e.Episode.Number)
            .DistinctBy(e => onePerShow ? e.Show.Key : e.Key);
    }

    public static Film[] Spotlight(Film[] movies, Film[] shows)
    {
        static IEnumerable<Film> Candidates(Film[] titles)
        {
            var described = titles.Where(f => !string.IsNullOrWhiteSpace(f.Overview)).Take(6).ToArray();
            return described.Length == 0 ? titles.Take(6) : described;
        }
        var entries = new[] {movies,shows}.SelectMany(list => Candidates(list).Select((film,i) => (film,i)))
            .OrderBy(item => item.i).Take(6).Select(item => item.film).ToArray();
        return entries.Length != 0 ? entries : Film.Spotlight;
    }
}

public sealed class CatalogListing(CatalogFeed feed)
{
    public CatalogFeed Feed => feed;
    public CatalogPage Page { get; private set; } = CatalogPage.Empty;
    public bool Loading { get; private set; }
    public DateTimeOffset? LastSuccess { get; private set; }
    public string? Error { get; private set; }
    public bool RetryMore { get; private set; }
    public bool HasExactMatch => Page.Films.Any(ExactMatch);
    private bool ExactMatch(Film film) => film.Name.Trim().Equals(feed.Query.Trim(),StringComparison.OrdinalIgnoreCase);
    public IEnumerable<Film> SearchResults(MediaSort order) => order == MediaSort.Relevance
        ? Page.Films.OrderByDescending(ExactMatch)
        : order.Titles(Page.Films);
    private DateTimeOffset? lastAttempt;
    private int pages;

    public bool NeedsRefresh(DateTimeOffset now) => !Loading && (lastAttempt == null || now < lastAttempt ||
        now - lastAttempt >= (Error == null ? TimeSpan.FromHours(4) : TimeSpan.FromMinutes(5)));

    public async Task Load(Catalog catalog, DateTimeOffset now, CancellationToken ct, bool more = false)
    {
        if (Loading || more && !Page.HasMore) return;
        Loading = true;
        try
        {
            // Stage the original depth before replacing anything. Never lose
            // good pages, the last success time, or the cursor to a failed refresh.
            var result = more ? Page : CatalogPage.Empty;
            int depth = more ? pages : 0;
            int target = more ? pages + 1 : Math.Max(1,pages);
            int initial = result.Films.Length;
            do
            {
                var next = await catalog.GetPage(feed,result.Count,ct);
                ct.ThrowIfCancellationRequested();
                result = result.Append(next);
                depth++;
            }
            while (result.HasMore && (depth < target || result.Films.Length == initial && depth < target + 2));
            Page = result;
            pages = depth;
            if (!more) LastSuccess = lastAttempt = now;
            Error = null;
        }
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            Error = UserError.Explain(ex);
            RetryMore = more;
            if (!more) lastAttempt = now;
            if (feed is { Kind:Kind.Movie, Query.Length: > 0 } && Page.Films.Length == 0)
                Page = Page with { Films = Film.OpenFilms.Where(f => f.Name.Contains(feed.Query,StringComparison.OrdinalIgnoreCase)).ToArray() };
        }
        catch (Exception) when (ct.IsCancellationRequested) { }
        finally { Loading = false; }
    }
}

public sealed class BrowseState
{
    public DateTimeOffset Now { get; private set; } = DateTimeOffset.Now;
    public DiscoveryCalendar Calendar => new(DateOnly.FromDateTime(Now.DateTime));
    private readonly Dictionary<CatalogFeed,CatalogListing> listings = [];
    public BrowseFilter[] Filters { get; } = [new(),new()];
    public event Action? Changed;

    public CatalogListing[] Lists(CatalogFeed[] feeds) =>
        feeds.Select(f => listings.GetValueOrDefault(f)).OfType<CatalogListing>().ToArray();

    public Film[] Spotlight => DiscoveryCalendar.Spotlight(
        listings.GetValueOrDefault(new(Kind.Movie))?.Page.Films ?? [],
        listings.GetValueOrDefault(new(Kind.Series))?.Page.Films ?? []);

    public async Task Refresh(Catalog catalog, DateTimeOffset now, CancellationToken ct, bool force = false)
    {
        if (ct.IsCancellationRequested) return;
        var dayChanged = Calendar.Today != DateOnly.FromDateTime(now.DateTime);
        Now = now;
        var active = Calendar.Home.Concat(Calendar.Feeds(Kind.Movie,Filters[0]))
            .Concat(Calendar.Feeds(Kind.Series,Filters[1])).ToHashSet();
        foreach (var feed in listings.Keys.Except(active).ToArray()) listings.Remove(feed);
        var pending = new List<Task>();
        foreach (var feed in active)
        {
            if (!listings.TryGetValue(feed,out var list)) listings[feed] = list = new(feed);
            if (force || list.NeedsRefresh(now)) pending.Add(Load(list));
        }
        if (pending.Count > 0 || dayChanged) Changed?.Invoke();
        await Task.WhenAll(pending);

        async Task Load(CatalogListing list)
        {
            await list.Load(catalog,now,ct);
            if (!ct.IsCancellationRequested) Changed?.Invoke();
        }
    }

    public (bool Busy, bool Failed, DateTimeOffset? Date) Status(CatalogFeed[] feeds)
    {
        var lists = Lists(feeds);
        return (lists.Length != feeds.Length || lists.Any(l => l.Loading), lists.Any(l => l.Error != null),
            lists.Length != feeds.Length || lists.Any(l => l.LastSuccess == null) ? null : lists.Min(l => l.LastSuccess));
    }

    public static string Age(DateTimeOffset date, DateTimeOffset now)
    {
        int minutes = (int)(now-date).TotalMinutes;
        if (minutes < 1) return "Updated just now";
        if (minutes < 60) return $"Updated {minutes} min ago";
        if (minutes < 1440) return $"Updated {minutes/60} hr ago";
        return $"Updated {minutes/1440}d ago";
    }
}
