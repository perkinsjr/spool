using System.Text.Json;
using System.Text.RegularExpressions;

namespace Spool;

public sealed class Catalog(Network network, TimeSpan? searchTimeout = null)
{
    private const string Base = "https://v3-cinemeta.strem.io";
    private static string Category(Kind kind) => kind == Kind.Series ? "series" : "movie";
    private static bool ValidId(string id) => Regex.IsMatch(id, @"\Att[0-9]{1,20}\z");
    private static bool ArchiveId(string id) => Regex.IsMatch(id, @"\A[A-Za-z0-9][A-Za-z0-9_.-]*\z");

    public async Task<Film[]> Browse(Kind kind, string query = "", string genre = "", int skip = 0, CancellationToken ct = default)
        => (await GetPage(new(kind,query,genre),skip,ct).ConfigureAwait(false)).Films;

    public async Task<CatalogPage> GetPage(CatalogFeed feed, int skip, CancellationToken ct)
    {
        var query = feed.Query.Trim();
        if (query.Length == 0) return await FetchPage(feed,skip,ct).ConfigureAwait(false);
        if (!Source.IsSearch(query)) throw new UserError("Use Add link for a download address or torrent.");

        // Limit only title lookups. Each source can recover independently, and
        // navigating away cancels both the in-flight request and any retry.
        async Task<CatalogPage> Attempt()
        {
            ct.ThrowIfCancellationRequested();
            using var request = CancellationTokenSource.CreateLinkedTokenSource(ct);
            request.CancelAfter(searchTimeout ?? TimeSpan.FromSeconds(6));
            return await FetchPage(feed,skip,request.Token).WaitAsync(request.Token).ConfigureAwait(false);
        }

        try { return await Attempt().ConfigureAwait(false); }
        catch (Exception ex) when (!ct.IsCancellationRequested && ex is OperationCanceledException or HttpRequestException)
        {
            await Task.Delay(250,ct).ConfigureAwait(false);
            return await Attempt().ConfigureAwait(false);
        }
    }

    private async Task<CatalogPage> FetchPage(CatalogFeed feed, int skip, CancellationToken ct)
    {
        var kind = feed.Kind;
        var query = feed.Query.Trim();
        if (kind == Kind.Archive)
        {
            var archive = await ArchiveSearch(query,skip,ct).ConfigureAwait(false);
            return new(archive,[],archive.Length,archive.Length == 30);
        }
        var args = new List<string>();
        if (query != "") args.Add("search=" + Uri.EscapeDataString(query));
        if (feed.Year is {} year) args.Add("genre=" + year);
        else if (feed.Genre != "") args.Add("genre=" + Uri.EscapeDataString(feed.Genre));
        if (skip > 0) args.Add("skip=" + skip);
        var suffix = args.Count == 0 ? "" : "/" + string.Join('&', args);
        var endpoint = feed.Year == null ? "top" : "year";
        var root = await network.Json($"{Base}/catalog/{Category(kind)}/{endpoint}{suffix}.json", ct).ConfigureAwait(false);
        var rows = root.Field("metas");
        if (rows.ValueKind != JsonValueKind.Array) throw new UserError("The catalog didn’t return any listings.");
        var result = new List<Film>();
        var episodes = new List<AiredEpisode>();
        var ids = new HashSet<string>();
        foreach (var row in rows.Array())
        {
            if (ParseFilm(row,kind) is not {} film) continue;
            var videos = row.Field("videos").Array();
            if (kind == Kind.Series && film.Released == null)
            {
                var first = videos.FirstOrDefault(v => ParseEpisode(v) is {Season:1,Number:1});
                film = film with { Released = Film.ReleaseDay(first.Text("released",first.Text("firstAired"))) };
            }
            if (!feed.Matches(film) || !ids.Add(film.Id)) continue;
            result.Add(film);
            if (kind == Kind.Series && query == "" && feed.Genre == "")
                foreach (var video in videos)
                    if (ParseEpisode(video) is {} episode &&
                        AiredEpisode.Timestamp(video.Text("released",video.Text("firstAired"))) is {} date)
                        episodes.Add(new(film,episode,date));
        }
        if (query.Length > 0 && skip == 0 && kind == Kind.Movie)
            foreach (var film in Film.OpenFilms.Where(f => f.Name.Contains(query, StringComparison.OrdinalIgnoreCase)))
                if (result.All(f => f.Id != film.Id)) result.Insert(0,film);
        return new(result.ToArray(),episodes.ToArray(),rows.GetArrayLength(),root.Flag("hasMore") ?? rows.GetArrayLength() >= 25);
    }

    private static Episode? ParseEpisode(JsonElement video)
    {
        var season = video.Number("season");
        var number = video.Number("episode") ?? video.Number("number");
        return season is >= 0 and < 1000 && number is >= 0 and < 10000
            ? new((int)season,(int)number,video.Text("name",video.Text("title"))) : null;
    }

    private static Film? ParseFilm(JsonElement raw, Kind kind)
    {
        var id = raw.Text("id");
        if (!ValidId(id) || raw.Text("name") == "") return null;
        return new(id,kind,raw.Text("name"),raw.Text("releaseInfo",raw.Text("year")),raw.Text("imdbRating"),
            raw.Strings("genres") is { Length: > 0 } genres ? genres : raw.Strings("genre"),
            raw.Text("runtime"),raw.Text("description"),Film.ReleaseDay(raw.Text("released")));
    }

    public async Task<Details> Details(Film film, CancellationToken ct)
    {
        if (film.Kind == Kind.Archive) return new(film,[],[],[]);
        if (!ValidId(film.Id)) throw new UserError("Invalid title ID.");
        var root = await network.Json($"{Base}/meta/{Category(film.Kind)}/{film.Id}.json",ct).ConfigureAwait(false);
        var raw = root.Field("meta");
        var detail = ParseFilm(raw,film.Kind);
        if (detail == null || detail.Id != film.Id) throw new UserError("The catalog couldn’t find this title.");
        var episodes = raw.Field("videos").Array().Select(ParseEpisode).OfType<Episode>();
        return new(detail, episodes.DistinctBy(e => e.Code).OrderBy(e => e.Season == 0).ThenBy(e => e.Season)
            .ThenBy(e => e.Number).ToArray(),raw.Strings("cast"),raw.Strings("director"));
    }

    public static IEnumerable<Release> OpenSources(Film film)
    {
        if (film.Kind != Kind.Movie || Film.OpenFilms.FirstOrDefault(f => f.Id == film.Id) is not {} open) yield break;
        if (open.Id == "tt1254207")
            yield return new(Source.Parse("https://media.w3.org/2010/05/bunny/movie.mp4"),"Big Buck Bunny.mp4","W3C","Big Buck Bunny.mp4", Bytes:249224577);
        var slug = open.Name.ToLowerInvariant().Replace(' ','-');
        yield return new(Source.Parse($"https://webtorrent.io/torrents/{slug}.torrent"), open.Name + " · Blender Open Movie", "WebTorrent");
    }

    public async Task<Release[]> Releases(Film film, Episode? episode, CancellationToken ct)
    {
        if (film.Kind == Kind.Archive) return await ArchiveReleases(film,ct).ConfigureAwait(false);
        if (!ValidId(film.Id) || (film.Kind == Kind.Series && episode == null)) return [];
        var suffix = episode == null ? "" : $":{episode.Season}:{episode.Number}";
        var root = await network.Json($"https://torrentio.strem.fun/stream/{Category(film.Kind)}/{film.Id}{suffix}.json",ct).ConfigureAwait(false);
        if (root.Field("streams").ValueKind != JsonValueKind.Array) throw new UserError("The source index didn’t respond as expected.");
        return root.Field("streams").Array().Select(ParseStream).OfType<Release>().DistinctBy(r => r.Input.Hash).ToArray();
    }

    private static Release? ParseStream(JsonElement item)
    {
        string hash = item.Text("infoHash");
        if (!Source.ValidHash(hash)) return null;
        string text = item.Text("title");
        string Capture(string pattern) => Regex.Match(text,pattern,RegexOptions.IgnoreCase|RegexOptions.CultureInvariant).Groups[1].Value.Trim();
        var filename = Media.Leaf(item.Field("behaviorHints").Text("filename"));
        string name = text.Split('\n')[0].Trim();
        if (name == "") name = filename == "" ? "Torrent" : filename;
        var provider = Capture(@"⚙️?\s*([^\n]+)");
        var quality = new[] { item.Text("name"),filename,name }.Select(Release.QualityOf).FirstOrDefault(q => q != "") ?? "";
        return new(Source.Parse(hash),name,provider == "" ? "Torrentio" : provider,filename,
            quality,Size: Capture(@"💾\s*([0-9.,]+\s*[kmgt]i?b)"),
            Seeds:int.TryParse(Capture(@"👤\s*([0-9]+)"),out var n) ? n : null);
    }

    private async Task<Film[]> ArchiveSearch(string term, int skip, CancellationToken ct)
    {
        string words = Regex.Replace(term,@"[^\p{L}\p{Nd}]+"," ").Trim();
        string q = "mediatype:movies AND (collection:feature_films OR collection:classic_tv OR collection:animationandcartoons OR collection:opensource_movies) AND NOT access-restricted-item:true";
        if (words != "") q += $" AND title:(\"{words}\")";
        var root = await network.Json($"https://archive.org/advancedsearch.php?q={Uri.EscapeDataString(q)}&fl%5B%5D=identifier,title,year,date&sort%5B%5D=downloads%20desc&rows=30&page={1+skip/30}&output=json",ct).ConfigureAwait(false);
        var docs = root.Field("response").Field("docs");
        if (docs.ValueKind != JsonValueKind.Array) throw new UserError("Internet Archive couldn’t return results.");
        return docs.Array().Where(d => ArchiveId(d.Text("identifier")) && d.Text("title") != "")
            .Select(d => new Film(d.Text("identifier"),Kind.Archive,d.Text("title"),d.Text("year"),
                Released:Film.ReleaseDay(d.Text("date")))).ToArray();
    }

    private async Task<Release[]> ArchiveReleases(Film film, CancellationToken ct)
    {
        if (!ArchiveId(film.Id)) throw new UserError("Invalid Internet Archive item.");
        var root = await network.Json($"https://archive.org/metadata/{film.Id}",ct).ConfigureAwait(false);
        var server = root.Text("server",root.Text("d1"));
        var dir = root.Text("dir");
        var path = Regex.IsMatch(server,@"\A[A-Za-z0-9.-]+\.archive\.org\z") &&
            dir.EndsWith("/items/" + film.Id) && Regex.IsMatch(dir,@"\A/[A-Za-z0-9/_.-]+\z") && !dir.Contains("..")
            ? $"https://{server}{dir}" : $"https://archive.org/download/{film.Id}";
        var list = new List<Release>();
        foreach (var file in root.Field("files").Array())
        {
            var name = file.Text("name");
            var torrent = Media.Extension(name) == "torrent";
            if ((!torrent && !Media.Video(name)) || file.Flag("private") == true ||
                file.Text("private").ToLowerInvariant() is "1" or "true" || name.Split('/').Any(f => f is "." or ".." or "")) continue;
            var url = path + "/" + string.Join("/", name.Split('/').Select(Uri.EscapeDataString));
            var quality = file.Number("height") is { } h ? $"{h}p" : Release.QualityOf(name);
            list.Add(new(Source.Parse(url),Media.Leaf(name),"Internet Archive",torrent ? null : Media.Leaf(name),
                quality,torrent ? 0 : file.Number("size") ?? 0));
        }
        return list.OrderByDescending(r => r.Rank).ToArray();
    }
}
