namespace Spool;

public sealed partial class Library
{
    public Movie[] QueuedMovies()
    {
        var files = Movies.DistinctBy(m => m.Id).ToDictionary(m => m.Id);
        return PlayQueue.Select(id => files.GetValueOrDefault(id)).OfType<Movie>().ToArray();
    }

    public bool AddToQueue(Movie movie)
    {
        if (PlayQueue.Contains(movie.Id)) return false;
        PlayQueue.Add(movie.Id);
        return true;
    }

    public void QueueSeason(LocalSeason season)
    {
        // Complete a partially queued season where its first episode was already queued.
        var copies = season.Episodes.Select(e => e.Movie.Id).ToHashSet();
        int index = PlayQueue.FindIndex(copies.Contains);
        PlayQueue.RemoveAll(copies.Contains);
        PlayQueue.InsertRange(index < 0 ? PlayQueue.Count : index,season.Playlist().Select(m => m.Id));
    }

    public Movie? StartQueue(IEnumerable<Movie> movies)
    {
        var ready = movies.SkipWhile(m => !File.Exists(m.Path)).ToArray();
        if (ready.Length == 0) return null;
        PlayQueue.Clear();
        PlayQueue.AddRange(ready.Select(m => m.Id));
        return ready[0];
    }

    // Only the active head of the queue can move it forward. Closing a video never consumes it.
    public Movie? AdvanceQueue(Movie current, Movie? to = null)
    {
        if (PlayQueue.Count == 0 || PlayQueue[0] != current.Id) return null;
        var remaining = QueuedMovies().Skip(1).SkipWhile(m => to != null && m != to).ToArray();
        if (to != null && remaining.Length == 0) return null;
        PlayQueue.Clear();
        return StartQueue(remaining);
    }
}
