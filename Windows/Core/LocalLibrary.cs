using System.Text.RegularExpressions;

namespace Spool;

// Snapshot the displayed entries, including alternate copies that playback skips.
// Don't repeat a title search when the user confirms or include later downloads.
public sealed class LibraryRemoval
{
    public string Question { get; }
    public string Detail { get; }
    public IReadOnlyList<Movie> Movies { get; }
    internal LocalVideoFile[] Files { get; }
    public int VerifiedCount => Files.Length;
    public bool CanRecycle => VerifiedCount > 0;

    public LibraryRemoval(Movie movie)
    {
        Movies = [movie];
        Question = "Remove from library?";
        Detail = movie.Path;
        Files = Inspect(Movies);
    }

    public LibraryRemoval(LocalEntry show, LocalSeason? season = null)
    {
        var seasons = season == null ? show.Seasons : [season];
        Movies = seasons.SelectMany(s => s.Episodes).Select(e => e.Movie).ToArray();
        Question = season == null ? "Remove entire show?" : $"Remove {season.Name}?";
        var year = show.Film?.Year.Trim();
        var name = string.IsNullOrEmpty(year) ? show.Name : $"{show.Name} ({year})";
        var videos = Movies.Count == 1 ? "1 video" : $"{Movies.Count} videos";
        if (Movies.Count > seasons.Sum(s => s.Count)) videos += " (including extra copies)";
        Detail = name + "\n" + Format.Join(season?.Name ?? show.SeasonSummary,videos);
        Files = Inspect(Movies);
    }

    private static LocalVideoFile[] Inspect(IEnumerable<Movie> movies) =>
        movies.Select(m => new LocalVideoFile(m)).Where(f => f.CanRecycle).ToArray();
}

internal sealed class LocalVideoFile(Movie movie)
{
    public Movie Movie { get; } = movie;
    private sealed record Stamp(long Size,DateTime Created,DateTime Modified);
    private readonly Stamp? file = Inspect(movie);
    public bool CanRecycle => file != null;

    private static Stamp? Inspect(Movie movie)
    {
        var path = movie.Path;
        if (!Path.IsPathFullyQualified(path) || !Media.Video(path) || path.IndexOfAny(['*','?','\0']) >= 0) return null;
        try
        {
            var info = new FileInfo(path);
            if (!info.Exists || (info.Attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != 0 ||
                (movie.Bytes != 0 && movie.Bytes != info.Length)) return null;
            return new(info.Length,info.CreationTimeUtc,info.LastWriteTimeUtc);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException) { return null; }
    }

    internal void Verify()
    {
        if (file == null || file != Inspect(Movie))
            throw new UserError("The file changed or is unavailable. Check it in Explorer before trying again.");
    }

    internal void Recycle(Action<string> recycle)
    {
        Verify();
        recycle(Movie.Path);
        if (File.Exists(Movie.Path)) throw new UserError("Windows couldn’t remove the video. It’s still in your library.");
    }
}

public sealed record LocalEpisode(Movie Movie, Episode Episode)
{
    public string Label => string.IsNullOrWhiteSpace(Episode.Name) ? $"Episode {Episode.Number}" : $"E{Episode.Number}  ·  {Episode.Name}";
}

public sealed record LocalSeason(int Number, LocalEpisode[] Episodes)
{
    public string Name => Number == 0 ? "Specials" : $"Season {Number}";
    public int Count => Episodes.DistinctBy(e => e.Episode.Number).Count();
    public int Watched => Episodes.Where(e => e.Movie.Finished).DistinctBy(e => e.Episode.Number).Count();

    // Show every copy in the library but play just one available file per episode.
    public Movie[] Playlist(LocalEpisode? from = null) => Episodes
        .SkipWhile(e => from != null && e.Movie != from.Movie)
        .GroupBy(e => e.Episode.Number)
        .Select(g => g.FirstOrDefault(e => File.Exists(e.Movie.Path)) ?? g.First())
        .Select(e => e.Movie).ToArray();
}

public sealed record LocalEntry(string Id, string Name, Film? Film, Movie[] Movies, LocalSeason[] Seasons)
{
    public bool IsShow => Seasons.Length != 0;
    public string SeasonSummary
    {
        get
        {
            if (Seasons.Length <= 1) return Seasons.FirstOrDefault()?.Name ?? "";
            var specials = Seasons[^1].Number == 0;
            int count = Seasons.Length - (specials ? 1 : 0);
            var label = count == 1 ? Seasons[0].Name : $"{count} seasons";
            return specials ? label + " + Specials" : label;
        }
    }
}

// Derived from local metadata and names only. Never rename files or rewrite saved selections.
public static class LocalLibrary
{
    private static string Clean(string text) => Regex.Replace(text, @"[._\s]+", " ").Trim(' ','-','–','—','·','[');

    public static (string Show, Episode Episode)? Identify(Movie movie)
    {
        var film = movie.Selection.Film;
        if (film != null && film.Kind != Kind.Series) return null;
        if (film != null && movie.Selection.Episode is {} known) return (film.Name,known);
        var stem = Path.GetFileNameWithoutExtension(Media.Leaf(movie.Path));
        var tag = Episode.MatchTag(Regex.Replace(stem, @"(?i)\bseason[ ._-]*(\d{1,3})[ ._-]+ep(?:isode)?[ ._-]*(\d{1,4})\b", "S$1E$2"));
        var folder = Path.GetDirectoryName(movie.Path) ?? "";
        var season = Regex.Match(Path.GetFileName(folder), @"(?i)^(?:season[ ._-]*|s)([0-9]{1,3})$");
        var episode = movie.Selection.Episode ?? tag?.Episode;
        if (episode == null && season.Success)
        {
            var number = Regex.Match(stem, @"(?i)^(?:e(?:p(?:isode)?)?[ ._-]*)?([0-9]{1,3})(?=$|[ ._-])");
            if (number.Success) episode = new(int.Parse(season.Groups[1].Value),int.Parse(number.Groups[1].Value));
        }
        if (episode == null) return null;
        if (film != null) return (film.Name,episode);
        if (episode is { Season: >= 100, Number: >= 100 }) return null; // e.g. 640x480
        var name = Clean(tag?.Prefix ?? "");
        if (name.Length == 0)
        {
            var parent = season.Success ? Path.GetDirectoryName(folder) ?? "" : folder;
            if (parent.Equals(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),StringComparison.OrdinalIgnoreCase)) return null;
            name = Clean(Path.GetFileName(parent));
            if (name.ToLowerInvariant() is "" or "spool" or "videos" or "movies" or "downloads" or "desktop" or "tv shows") return null;
        }
        return (name,episode);
    }

    public static LocalEntry[] Group(List<Movie> movies)
    {
        var series = movies.Select(m => m.Selection.Film).OfType<Film>().Where(f => f.Kind == Kind.Series)
            .DistinctBy(f => f.Key).ToDictionary(f => f.Key);
        // Only merge imported episodes into a catalog show if there is no ambiguity.
        var byName = series.Values.GroupBy(f => Clean(f.Name),StringComparer.OrdinalIgnoreCase)
            .Where(g => g.Count() == 1).ToDictionary(g => g.Key,g => g.Single().Key,StringComparer.OrdinalIgnoreCase);
        var groups = movies.Select(movie =>
        {
            var info = Identify(movie);
            string id = info == null ? movie.Id.ToString() : movie.Selection.Film?.Key ??
                byName.GetValueOrDefault(info.Value.Show) ?? "local:" + info.Value.Show.ToUpperInvariant();
            return (id,movie,info);
        }).GroupBy(item => item.id);
        return groups.Select(group =>
        {
            var first = group.First();
            if (first.info == null) return new LocalEntry(group.Key,first.movie.Name,first.movie.Selection.Film,[first.movie],[]);
            var film = series.GetValueOrDefault(group.Key);
            var seasons = group.Select(item => new LocalEpisode(item.movie,item.info!.Value.Episode))
                .GroupBy(item => item.Episode.Season).OrderBy(g => g.Key == 0 ? int.MaxValue : g.Key)
                .Select(g => new LocalSeason(g.Key,g.OrderBy(item => item.Episode.Number).ToArray())).ToArray();
            return new LocalEntry(group.Key,film?.Name ?? first.info.Value.Show,film,group.Select(i => i.movie).ToArray(),seasons);
        }).ToArray();
    }
}
