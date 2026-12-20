using System.Globalization;
using System.Text.RegularExpressions;

namespace Spool;

public enum SortSection { Movies, Shows, Search, Watchlist, Library }
public enum MediaSort { Popular, Relevance, Recent, Played, Size, Newest, Oldest, Title, ReverseTitle, Rating }

public static class Sorting
{
    private static readonly IComparer<string> Names = Comparer<string>.Create((a,b) =>
        CultureInfo.CurrentCulture.CompareInfo.Compare(a,b,CompareOptions.IgnoreCase | CompareOptions.NumericOrdering));

    public static MediaSort[] Options(this SortSection section)
    {
        MediaSort[] common = [MediaSort.Newest, MediaSort.Oldest, MediaSort.Title, MediaSort.ReverseTitle, MediaSort.Rating];
        return section switch
        {
            SortSection.Search => [MediaSort.Relevance, ..common],
            SortSection.Watchlist => [MediaSort.Recent, ..common],
            SortSection.Library => [MediaSort.Played, MediaSort.Recent, ..common, MediaSort.Size],
            _ => [MediaSort.Popular, ..common]
        };
    }
    public static MediaSort OrderFor(this Library state, SortSection section)
    {
        var options = section.Options();
        return Enum.TryParse<MediaSort>(state.SortOrders.GetValueOrDefault(section.ToString()),out var saved) &&
            options.Contains(saved) ? saved : options[0];
    }

    public static bool ByDate(this MediaSort order) => order is MediaSort.Newest or MediaSort.Oldest;

    public static string? Detail(this MediaSort order, Film? film) => order switch
    {
        MediaSort.Newest or MediaSort.Oldest => film?.ReleaseLabel,
        MediaSort.Rating when Rank(order,film,"") != null => "★ " + film!.Rating,
        _ => null
    };

    public static IEnumerable<Film> Titles(this MediaSort order,IEnumerable<Film> films) =>
        Ordered(order,films,f => f.Name,f => f);

    public static IEnumerable<Movie> Videos(this MediaSort order,IEnumerable<Movie> movies) =>
        order == MediaSort.Relevance
            ? movies.OrderByDescending(m => m.Resume).ThenBy(m => m.Finished).ThenByDescending(m => m.Played)
            : Ordered(order,movies,m => m.Name,m => m.Selection.Film);

    public static IEnumerable<LocalEntry> Entries(this MediaSort order,IEnumerable<LocalEntry> entries) => order switch
    {
        MediaSort.Played => entries.OrderByDescending(e => e.Movies.Max(m => m.Played)),
        MediaSort.Size => entries.OrderByDescending(e => e.Movies.Sum(m => (double)m.Bytes)),
        _ => Ordered(order,entries,e => e.Name,e => e.Film)
    };

    // Sorting is a projection. Keep provider order and pagination independent of the display order.
    private static IEnumerable<T> Ordered<T>(MediaSort order,IEnumerable<T> items,Func<T,string> name,Func<T,Film?> film)
    {
        if (order == MediaSort.Title) return items.OrderBy(name,Names);
        if (order == MediaSort.ReverseTitle) return items.OrderByDescending(name,Names);
        if (!order.ByDate() && order != MediaSort.Rating) return items;

        var ranked = items.Select(item => (Item:item, Value:Rank(order,film(item),name(item))));
        return ranked.OrderBy(x => x.Value == null)
            .ThenBy(x => order == MediaSort.Oldest ? x.Value : -x.Value)
            .ThenBy(x => name(x.Item),Names).Select(x => x.Item);
    }

    private static double? Rank(MediaSort order, Film? film, string name)
    {
        if (order == MediaSort.Rating)
            return double.TryParse(film?.Rating,NumberStyles.Float,CultureInfo.InvariantCulture,out var score) &&
                score is > 0 and <= 10 ? score : null;
        if (film?.Released is {} day) return day.DayNumber;
        // Use the premiere year for ranges and a standalone filename year for imports.
        var year = film == null
            ? Regex.Match(name,@"[ ._(\[-]((?:18[89]|19[0-9]|20[0-9])[0-9])(?=$|[ ._)\]-])").Groups[1].Value
            : film.Year.Trim() is { Length: >= 4 } range ? range[..4] : "";
        return Film.ReleaseDay(year + "-01-01")?.DayNumber;
    }
}
