using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Spool;

public record Pending(long User, CloudId Item, string Name, Selection Selection, bool Automatic, DateTimeOffset Submitted);

public enum Phase { Queued, Saving, Paused, Failed }

public sealed class Transfer
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public RemoteFile? Origin { get; init; }
    // Only public, permanent W3C and Internet Archive addresses. Signed TorBox links never enter the queue.
    public Uri? PublicSource { get; init; }
    public required string Filename { get; init; }
    public required string Folder { get; init; }
    public long Size { get; init; }
    public Selection Selection { get; init; } = new();
    public Phase Phase { get; set; }
    public bool KeepOnTorBox { get; set; }
    public string? Error { get; set; }
    [JsonIgnore] public string Partial => Path.Combine(Folder, $".spool-{Id:N}.part");
    [JsonIgnore] public long Received { get; set; }
    [JsonIgnore] public long Total { get; set; }
    [JsonIgnore] public long Speed { get; set; }
    [JsonIgnore] public double Progress => Total > 0 ? Math.Clamp((double)Received / Total,0,1) : 0;
    [JsonIgnore] public bool IsActive => Phase is Phase.Queued or Phase.Saving;
}

public sealed class Movie
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public required string Path { get; init; }
    public RemoteFile? Origin { get; init; }
    public Selection Selection { get; init; } = new();
    public long Bytes { get; init; }
    public double Position { get; set; }
    public double Duration { get; set; }
    public DateTimeOffset? Played { get; set; }
    public bool Finished { get; set; }
    [JsonIgnore] public string Name => Selection.Film == null ? System.IO.Path.GetFileNameWithoutExtension(Path) : Selection.DisplayName;
    [JsonIgnore] public string PlaybackTitle => LocalLibrary.Identify(this) is {} info ? Format.Join(info.Show,info.Episode.Code) : Name;
    public bool Matches(string term) => Name.Contains(term,StringComparison.OrdinalIgnoreCase) ||
        System.IO.Path.GetFileName(Path).Contains(term,StringComparison.OrdinalIgnoreCase) ||
        Selection.Episode?.Name.Contains(term,StringComparison.OrdinalIgnoreCase) == true ||
        PlaybackTitle.Contains(term,StringComparison.OrdinalIgnoreCase);
    [JsonIgnore] public bool Resume => Position >= 3 && !Finished;
    [JsonIgnore] public double Progress => Finished ? 1 : Duration > 0 ? Math.Clamp(Position / Duration,0,1) : 0;
}

public sealed partial class Library
{
    public List<Guid> PlayQueue { get; init; } = [];
    public List<Film> Watchlist { get; init; } = [];
    public Dictionary<string,string> SortOrders { get; set; } = [];
    public List<Movie> Movies { get; init; } = [];
    public List<Pending> Pending { get; init; } = [];
    public List<Transfer> Transfers { get; init; } = [];
    public string Folder { get; set; } = DefaultFolder;
    public bool Automatic { get; set; } = true;
    public HashSet<long> AutoDeleteUsers { get; init; } = [];
    public bool SoftwareVideo { get; set; }
    public int Volume { get; set; } = 80;

    public static string DefaultFolder
    {
        get
        {
            var root = Environment.GetFolderPath(Environment.SpecialFolder.MyVideos,Environment.SpecialFolderOption.DoNotVerify);
            if (root.Length == 0) root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),"Videos");
            return Path.Combine(root,"Spool");
        }
    }

    public void Remove(Movie movie)
    {
        Movies.Remove(movie);
        PlayQueue.Remove(movie.Id);
    }

    public Movie Import(string path, Selection? selection = null, RemoteFile? origin = null)
    {
        path = Path.GetFullPath(path);
        if (!Media.Video(path) || !File.Exists(path)) throw new UserError("Select a video file that’s available on this PC.");
        var existing = Movies.FirstOrDefault(m => string.Equals(m.Path,path,StringComparison.OrdinalIgnoreCase));
        if (existing != null) return existing;
        var movie = new Movie { Path = path, Bytes = new FileInfo(path).Length, Selection = selection ?? new(), Origin = origin };
        if (origin != null)
            foreach (var old in Movies.Where(m => m.Origin == origin && !File.Exists(m.Path)).ToList()) Remove(old);
        Movies.Insert(0,movie);
        return movie;
    }
}

public sealed class LibraryStore(string directory)
{
    public static string DefaultDirectory => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Spool");
    public string FilePath => Path.Combine(directory,"Library.json");
    internal string DataDirectory => directory;
    public string? Warning { get; private set; }
    private bool canWrite = true;

    internal static void AtomicWrite(string path, byte[] data)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllBytes(temp,data);
            File.Move(temp,path,overwrite:true);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }

    private static void Validate(Library state)
    {
        if (!Path.IsPathFullyQualified(state.Folder) || state.AutoDeleteUsers == null || state.Watchlist == null || state.Pending == null ||
            state.Movies == null || state.Transfers == null || state.Movies.Any(m => !Path.IsPathFullyQualified(m.Path) || !Media.Video(m.Path)) ||
            state.Transfers.Any(t => !Path.IsPathFullyQualified(t.Folder) || !(Media.Video(t.Filename) || Media.Subtitle(t.Filename)) ||
                (t.Origin != null ? t.PublicSource != null : t.PublicSource == null || !Links.PublicVideo(t.PublicSource))))
            throw new UserError("The library contains invalid file locations.");
    }

    public Library Load()
    {
        if (!File.Exists(FilePath)) return new();
        try
        {
            var library = JsonSerializer.Deserialize<Library>(File.ReadAllBytes(FilePath)) ?? throw new JsonException();
            Validate(library);
            library.SortOrders ??= [];
            var available = library.Movies.Select(m => m.Id).ToHashSet();
            library.PlayQueue.RemoveAll(id => !available.Remove(id));
            foreach (var t in library.Transfers)
            {
                if (t.Phase == Phase.Saving) t.Phase = Phase.Queued;
                t.Total = t.Size;
                if (File.Exists(t.Partial)) t.Received = new FileInfo(t.Partial).Length;
            }
            return library;
        }
        catch (Exception ex) when (ex is JsonException or UserError or ArgumentException or NullReferenceException)
        {
            try
            {
                File.Move(FilePath,Path.Combine(directory,$"Unreadable-{Guid.NewGuid():N}.json"));
                Warning = "The saved library was damaged. Spool kept a backup in its application data folder.";
            }
            catch { canWrite = false; }
        }
        catch { canWrite = false; }
        if (!canWrite) Warning = "Spool can’t open its library. Changes won’t be saved until you restore access and restart.";
        return new();
    }

    public void Save(Library state)
    {
        if (!canWrite) throw new UserError(Warning!);
        Validate(state);
        AtomicWrite(FilePath,JsonSerializer.SerializeToUtf8Bytes(state));
    }
}

public interface ICredentials
{
    string? Load();
    void Save(string key);
    void Forget();
}

public sealed class WindowsCredentials(string directory) : ICredentials
{
    private string Pathname => Path.Combine(directory,"TorBox.bin");
    public string? Load()
    {
        byte[] encrypted;
        try { encrypted = File.ReadAllBytes(Pathname); }
        catch (FileNotFoundException) { return null; }
        catch (DirectoryNotFoundException) { return null; }
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
        var bytes = ProtectedData.Unprotect(encrypted,null,DataProtectionScope.CurrentUser);
        try { return Encoding.UTF8.GetString(bytes); }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }
    public void Save(string key)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
        var bytes = Encoding.UTF8.GetBytes(key);
        try { LibraryStore.AtomicWrite(Pathname,ProtectedData.Protect(bytes,null,DataProtectionScope.CurrentUser)); }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }
    public void Forget()
    {
        // File.Exists also returns false on access errors. Never claim a
        // successful disconnect when Windows denied removal.
        try { File.Delete(Pathname); }
        catch (DirectoryNotFoundException) { }
    }
}
