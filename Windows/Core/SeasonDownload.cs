namespace Spool;

public sealed class Season(Details details, int number)
{
    public Film Title { get; } = details.Title;
    public string Name { get; } = number == 0 ? "Specials" : $"Season {number}";
    public Episode[] Episodes { get; } = details.Episodes.Where(e => e.Season == number)
        .DistinctBy(e => e.Number).OrderBy(e => e.Number).ToArray();
}

public enum SeasonStatus { Existing, Failed, Unavailable, NotCached, Cached, Uncached }
public sealed record SeasonRow(Episode Episode, SeasonStatus Status, Release[] Choices)
{
    public Release? Release => Choices.FirstOrDefault();
}
public sealed record SeasonPlan(Film Title, int Generation, bool CachedOnly, SeasonRow[] Rows)
{
    public int Count => Rows.Count(r => r.Release != null);
    public Queue<IGrouping<string,SeasonRow>> Groups(HashSet<string> remaining, HashSet<string> rejected) =>
        new(Rows.Where(r => remaining.Contains(r.Episode.Code))
            .Select(r => r with { Choices=r.Choices.Where(c => !rejected.Contains(c.Input.Hash!)).ToArray() })
            .Where(r => r.Release != null).GroupBy(r => r.Release!.Input.Hash!));
}

// Checking a different quality or switching cache policy reuses this read-only scan.
public sealed class SeasonSources(Season season, int generation, HashSet<string> existing,
    Dictionary<string,Release[]> sources, HashSet<string> cached)
{
    public static readonly string[] Qualities = ["4K","1080p","720p","480p"];

    public bool AlreadySaved => season.Episodes.All(e => existing.Contains(e.Code));

    public int Available(string quality, bool cachedOnly) => sources.Values.Count(releases =>
        releases.Any(r => r.Quality == quality && r.Input.Hash is {} hash && (!cachedOnly || cached.Contains(hash))));

    public SeasonPlan Plan(string quality, bool cachedOnly = true)
    {
        Dictionary<string,Release[]> candidates = [];
        Dictionary<string,int> coverage = [];
        SeasonStatus Filter(Episode episode)
        {
            if (existing.Contains(episode.Code)) return SeasonStatus.Existing;
            if (!sources.TryGetValue(episode.Code,out var releases)) return SeasonStatus.Failed;
            var matches = releases.Where(r => r.Input.Hash != null && r.Quality == quality && Qualities.Contains(quality)).ToArray();
            if (matches.Length == 0) return SeasonStatus.Unavailable;
            var hits = matches.Where(r => cached.Contains(r.Input.Hash!)).ToArray();
            if (cachedOnly && hits.Length == 0) return SeasonStatus.NotCached;
            // Even if uncached downloads are allowed, exhaust cached choices first.
            var eligible = hits.Length == 0 ? matches : hits;
            candidates[episode.Code] = eligible;
            foreach (var r in eligible) coverage[r.Input.Hash!] = coverage.GetValueOrDefault(r.Input.Hash!) + 1;
            return hits.Length == 0 ? SeasonStatus.Uncached : SeasonStatus.Cached;
        }
        var rows = season.Episodes.Select(e => new SeasonRow(e,Filter(e),[])).ToArray();
        // Prefer a common pack while retaining each episode's own filename hint.
        for (int i=0; i<rows.Length; i++)
            if (candidates.TryGetValue(rows[i].Episode.Code,out var choices))
                rows[i] = rows[i] with { Choices = choices.OrderByDescending(r => coverage[r.Input.Hash!]).ThenByDescending(r => r.Seeds).ToArray() };
        return new(season.Title,generation,cachedOnly,rows);
    }
}

public sealed partial class Session
{
    private HashSet<string> ExistingEpisodes(Film film)
    {
        var saved = Library.Movies.Where(m => m.Selection.Film?.Key == film.Key && File.Exists(m.Path)).Select(m => m.Selection);
        return saved.Concat(Jobs.Where(t => Media.Video(t.Filename)).Select(t => t.Selection)).Concat(Tracked.Select(p => p.Selection))
            .Where(s => s.Film?.Key == film.Key && s.Episode != null).Select(s => s.Episode!.Code).ToHashSet();
    }

    public async Task<SeasonSources> ScanSeason(Season season, CancellationToken ct, Action<string> progress)
    {
        if (Account == null || key == null) throw new UserError("Connect TorBox to check this season.");
        if (season.Title.Kind != Kind.Series || season.Episodes.Length == 0) throw new UserError("No episodes for this season.");
        int current = generation;
        var existing = ExistingEpisodes(season.Title);
        var needed = season.Episodes.Where(e => !existing.Contains(e.Code)).ToArray();
        Dictionary<string,Release[]> sources = [];
        async Task Lookup(Episode episode)
        {
            try { sources[episode.Code] = await Catalog.Releases(season.Title,episode,ct); }
            catch (Exception) when (!ct.IsCancellationRequested) { /* Missing entry is shown as a failed lookup. */ }
        }
        void CheckSession()
        {
            ct.ThrowIfCancellationRequested();
            if (closing || current != generation) throw new UserError("Your TorBox account changed. Check this season again.");
        }
        progress($"Finding sources for {needed.Length} episodes…");
        List<Task> active = [];
        int next = 0, completed = 0;
        while (next < needed.Length || active.Count > 0)
        {
            CheckSession();
            while (next < needed.Length && active.Count < 4) active.Add(Lookup(needed[next++]));
            var done = await Task.WhenAny(active);
            active.Remove(done);
            await done;
            CheckSession();
            progress($"Checked {++completed} of {needed.Length} episodes…");
        }
        CheckSession();
        progress("Checking the TorBox cache…");
        var hits = await Cached(sources.Values.SelectMany(x => x).Where(r => r.Quality.Length > 0),ct);
        CheckSession();
        return new(season,current,existing,sources,hits);
    }

    private bool addingSeason;
    public async Task<int> AddSeason(SeasonPlan plan, bool automatic, Action<int> progress, Func<bool>? shouldStop = null)
    {
        if (Account == null || key == null || generation != plan.Generation)
            throw new UserError("Your TorBox account changed. Check this season again.");
        if (addingSeason) throw new UserError("A season is already being added.");
        var user = Account.Id;
        var token = key;
        int added = 0;
        string? problem = null;
        var remaining = plan.Rows.Where(r => r.Release != null).Select(r => r.Episode.Code).ToHashSet();
        remaining.ExceptWith(ExistingEpisodes(plan.Title));
        HashSet<string> rejected = [];
        Dictionary<string,CloudId> accepted = [];
        var groups = plan.Groups(remaining,rejected);
        addingSeason = true;
        try
        {
            // Persist each group before the next request. Stop only between requests.
            while (groups.TryDequeue(out var group))
            {
                if (closing || shouldStop?.Invoke() == true) break;
                if (generation != plan.Generation) throw new UserError("Your TorBox account changed. Check this season again.");
                var batch = group.ToArray();
                var release = batch[0].Release!;
                var id = accepted.GetValueOrDefault(group.Key) ?? Items.FirstOrDefault(i => i.Id.Kind == CloudKind.Torrent && i.Ready && i.TorrentHash == group.Key)?.Id;
                try { id ??= await Box.Add(release.Input,token,lifetime.Token,plan.CachedOnly); }
                catch (Exception ex)
                {
                    rejected.Add(group.Key);
                    if (plan.CachedOnly && ex is BoxError { Code:"DOWNLOAD_NOT_CACHED" })
                    {
                        // Nothing was added. Try only other cached sources at this quality.
                        groups = plan.Groups(remaining,rejected);
                        if (groups.Sum(g => g.Count()) < remaining.Count)
                            problem = "Some episodes are no longer cached at this quality.";
                        continue;
                    }
                    remaining.ExceptWith(batch.Select(r => r.Episode.Code));
                    Expire(ex,plan.Generation);
                    problem ??= UserError.Explain(ex);
                    if (ex is BoxError { Status:401 or 429 } or BoxError { Code:"ACTIVE_LIMIT" }) break;
                    continue;
                }
                if (closing || generation != plan.Generation) throw new UserError("Your TorBox account changed. Check Downloads.");
                accepted[group.Key] = id;
                remaining.ExceptWith(batch.Select(r => r.Episode.Code));
                Track(user,id,release,batch.Select(r => new Selection(plan.Title,r.Episode,r.Release!.Filename)).ToArray(),automatic);
                added += batch.Length;
                progress(added);
            }
        }
        finally
        {
            addingSeason = false;
            if (added > 0 && generation == plan.Generation && !closing) _ = Refresh();
        }
        if (problem != null) throw new UserError($"Added {added} of {plan.Count} episodes. {problem}");
        return added;
    }
}
