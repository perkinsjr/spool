using System.Globalization;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Spool;

public enum Kind { Movie, Series, Archive }
public enum SourceType { Magnet, Torrent, Web }

public sealed record Film(string Id, Kind Kind, string Name, string Year = "", string Rating = "",
                          string[]? Genres = null, string Runtime = "", string Overview = "", DateOnly? Released = null)
{
    public static DateOnly? ReleaseDay(string value) => value.Length >= 10 &&
        DateOnly.TryParseExact(value.AsSpan(0,10),"yyyy-MM-dd",CultureInfo.InvariantCulture,DateTimeStyles.None,out var day)
            ? day : null;
    [JsonIgnore] public string ReleaseLabel => Released?.ToString("MMM d, yyyy",CultureInfo.CurrentCulture) ?? Year;
    [JsonIgnore] public string Key => $"{Kind}:{Id}";
    [JsonIgnore] public string Poster => Kind == Kind.Archive ? $"https://archive.org/services/img/{Id}"
        : $"https://images.metahub.space/poster/small/{Id}/img";
    [JsonIgnore] public string Background => Kind == Kind.Archive ? Poster
        : $"https://images.metahub.space/background/medium/{Id}/img";
    [JsonIgnore] public string Length => Runtime.EndsWith(" min") && int.TryParse(Runtime[..^4], out var m) && m >= 60
        ? $"{m / 60}h" + (m % 60 > 0 ? $" {m % 60}m" : "") : Runtime;
    [JsonIgnore] public string Metadata => Format.Join(Year, Length, string.Join(", ", Genres?.Take(3) ?? []));

    public static readonly Film[] Spotlight =
    [
        new("tt15239678", Kind.Movie, "Dune: Part Two", "2024", "8.4", ["Sci-Fi","Adventure"], "166 min",
            "Paul Atreides joins Chani and the Fremen in a fight for Arrakis. To stop a future only he can see, he must choose between love and destiny."),
        new("tt11280740", Kind.Series, "Severance", "2022–", "8.6", ["Drama","Mystery"], "50 min",
            "Mark’s team at Lumon has no memory of life outside the office. A meeting with a former colleague starts to unravel the divide."),
        new("tt1856101", Kind.Movie, "Blade Runner 2049", "2017", "8.0", ["Sci-Fi","Drama"], "164 min",
            "A discovery on a remote farm sends Officer K across a ruined landscape in search of a blade runner who vanished three decades ago."),
        new("tt0816692", Kind.Movie, "Interstellar", "2014", "8.7", ["Sci-Fi","Adventure"], "169 min",
            "As crops fail across Earth, a former pilot leaves his family to lead a mission beyond the solar system in search of a new home.")
    ];
    public static readonly Film[] OpenFilms =
    [
        new("tt1254207",Kind.Movie,"Big Buck Bunny","2008", Genres:["Animation"], Runtime:"10 min"),
        new("tt1727587",Kind.Movie,"Sintel","2010", Genres:["Animation"], Runtime:"15 min"),
        new("tt2285752",Kind.Movie,"Tears of Steel","2012", Genres:["Sci-Fi"], Runtime:"12 min")
    ];
}

public sealed record Episode(int Season, int Number, string Name = "")
{
    [JsonIgnore] public string Code => $"S{Season:D2}E{Number:D2}";
    public override string ToString() => Format.Join(Code, Name);
    public static Episode? Parse(string file) => MatchTag(Media.Leaf(file))?.Episode ?? MatchTag(file)?.Episode;

    internal static (string Prefix, Episode Episode)? MatchTag(string text)
    {
        var match = Regex.Match(text, @"(?:^|[^a-z0-9])(?:s(\d{1,3})[ ._-]*e|(\d{1,3})x)(\d{1,4})(?:[^0-9]|$)",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        if (match.Success && int.TryParse(match.Groups[1].Value + match.Groups[2].Value, out var season)
            && int.TryParse(match.Groups[3].Value, out var number)) return (text[..match.Index],new(season,number));
        return null;
    }
}
public sealed record Details(Film Title, Episode[] Episodes, string[] Cast, string[] Directors);
public sealed record Selection(Film? Film = null, Episode? Episode = null, string? Filename = null)
{
    [JsonIgnore] public string DisplayName => Format.Join(Film?.Name, Episode?.Code);
}
public sealed record Release(Source Input, string Name, string Provider, string? Filename = null,
                             string Quality = "", long Bytes = 0, string Size = "", int? Seeds = null)
{
    public int Rank => Quality switch { "4K" => 4, "1080p" => 3, "720p" => 2, "480p" => 1, _ => 0 };
    public static string QualityOf(string value)
    {
        if (value.Contains("2160") || value.Contains("4K",StringComparison.OrdinalIgnoreCase)) return "4K";
        foreach (var number in new[] { "1080","720","480" }) if (value.Contains(number)) return number + "p";
        return "";
    }
}

// Input values can be private links. They only live in the add dialog and the request to TorBox.
public sealed class Source
{
    public SourceType Type { get; }
    public string Value { get; }
    public string? Hash { get; }
    public bool Local { get; }
    public string Label => Type switch { SourceType.Magnet => "Magnet", SourceType.Torrent => "Torrent file", _ => "Direct link" };
    public string Description => Local ? Media.Leaf(Value) : Hash ?? new Uri(Value).Host;
    public bool PublicVideo => Type == SourceType.Web && Links.PublicVideo(new Uri(Value));

    private Source(SourceType type, string value, string? hash = null, bool local = false)
        => (Type, Value, Hash, Local) = (type, value, hash, local);

    public static bool ValidHash(string value) => Regex.IsMatch(value, @"\A(?:[A-Fa-f0-9]{40}|[a-zA-Z2-7]{32})\z");
    // Never display or persist signed URLs echoed as cloud file names.
    internal static bool PrivateText(string value, string? key)
    {
        var decoded = Uri.UnescapeDataString(value);
        return (!string.IsNullOrEmpty(key) && (value.Contains(key) || decoded.Contains(key))) ||
            Regex.IsMatch(decoded,@"https?://|(?:^|[?&\s])(?:token|access_token|api_key|signature|sig)=|^bearer\s+",RegexOptions.IgnoreCase);
    }

    public static bool IsSearch(string input, string? key = null)
    {
        string value = input.Trim();
        return value.Length is > 0 and <= 250 && !Guid.TryParse(value,out _) && !PrivateText(value,key)
            && !ValidHash(value) && !value.Contains("://") && !value.Contains('\\')
            && !Regex.IsMatch(value, @"^(?:/|~/|\.\.?/|[a-z]:|(?:https?|magnet|ftp|smb|file|data|urn):)", RegexOptions.IgnoreCase);
    }
    public static Source File(string path)
    {
        if (!Path.IsPathFullyQualified(path) || Media.Extension(path) != "torrent") throw new UserError("Choose a .torrent file.");
        return new(SourceType.Torrent, path, local: true);
    }
    public static Source Parse(string input)
    {
        var value = input.Trim();
        if (ValidHash(value)) value = "magnet:?xt=urn:btih:" + value;
        if (value.Length is 0 or > 32768 || value.Any(char.IsControl)) throw new UserError("Check the length and formatting of the link.");
        if (value.StartsWith("magnet:?", StringComparison.OrdinalIgnoreCase))
        {
            foreach (var pair in value[8..].Split('&'))
            {
                var kv = pair.Split('=', 2);
                if (kv.Length != 2 || !kv[0].Equals("xt",StringComparison.OrdinalIgnoreCase)) continue;
                var xt = Uri.UnescapeDataString(kv[1]);
                if (xt.StartsWith("urn:btih:", StringComparison.OrdinalIgnoreCase) && ValidHash(xt[9..]))
                    return new(SourceType.Magnet, value, xt[9..].ToLowerInvariant());
            }
            throw new UserError("This magnet needs a valid BitTorrent info hash.");
        }
        if (!value.Contains('\\') && Uri.TryCreate(value, UriKind.Absolute, out var uri) &&
            uri.Scheme is "http" or "https" && uri.Host.Length > 0 && uri.UserInfo == "")
        {
            if (Media.Extension(uri.LocalPath) != "torrent") return new(SourceType.Web, uri.AbsoluteUri);
            if (uri.Scheme == "https") return new(SourceType.Torrent, uri.AbsoluteUri);
            throw new UserError("Use an HTTPS torrent URL or open the .torrent file from your PC.");
        }
        throw new UserError("Paste a magnet, a torrent hash, or an HTTP or HTTPS file link.");
    }
}

public static class Media
{
    public static readonly string[] Videos = "mp4 m4v mov mkv webm avi mpg mpeg ts m2ts mts ogv ogm flv wmv vob 3gp mxf divx m2v rmvb".Split();
    public static readonly string[] Subtitles = "srt vtt ass ssa sub sup smi idx".Split();
    public static string Leaf(string path) => path.Replace('\\','/').Split('/').Last();
    public static string Extension(string path) => Path.GetExtension(Leaf(path)).TrimStart('.').ToLowerInvariant();
    public static bool Video(string path) => Videos.Contains(Extension(path));
    public static bool Subtitle(string path) => Subtitles.Contains(Extension(path));
    public static string Clean(string name)
    {
        var safe = Regex.Replace(Leaf(name), @"[\p{Cc}\p{Cf}<>:""/\\|?*]", "_").Trim(' ','.');
        if (safe.Length == 0) return "Download";
        if (Regex.IsMatch(safe, @"^(?:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|(?:LPT|COM)[0-9¹²³]) *(?:\.|$)", RegexOptions.IgnoreCase))
            safe = "_" + safe;
        if (safe.Length <= 176) return safe;
        var ext = Path.GetExtension(safe);
        return safe[..(char.IsHighSurrogate(safe[149]) ? 149 : 150)].TrimEnd(' ','.') + (ext.Length <= 24 ? ext : "");
    }
}

public static class Format
{
    public static string Join(params string?[] items) => string.Join("  ·  ",items.Where(s => !string.IsNullOrWhiteSpace(s)));
    public static string Bytes(long bytes)
    {
        if (bytes <= 0) return "—";
        double value = bytes;
        string[] labels = ["B","KB","MB","GB","TB","PB","EB"];
        int index = 0;
        while (value >= 1000 && index < labels.Length-1) { value /= 1000; index++; }
        return value.ToString(value < 10 ? "0.##" : "0.#", CultureInfo.CurrentCulture) + " " + labels[index];
    }
    public static string Time(double seconds)
    {
        var s = double.IsFinite(seconds) ? (int)Math.Clamp(seconds,0,31_536_000) : 0;
        return s < 3600 ? $"{s/60}:{s%60:D2}" : $"{s/3600}:{s/60%60:D2}:{s%60:D2}";
    }
}

public class UserError(string message) : Exception(message)
{
    public static string Explain(Exception e) => e switch
    {
        UserError => e.Message,
        UnauthorizedAccessException => "Spool can’t access the folder. Choose a writable location in Settings.",
        IOException => "Check the file, available disk space and folder permissions, then retry.",
        OperationCanceledException or TimeoutException => "The request timed out. Check your connection and try again.",
        HttpRequestException => "Couldn’t reach the server. Check your connection and try again.",
        _ => "Something went wrong. Try again or choose another source."
    };
}
