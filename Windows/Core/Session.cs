namespace Spool;

// Construct and invoke on the UI thread. The services perform network and file I/O off that context.
public sealed partial class Session
{
    private readonly LibraryStore store;
    private readonly ICredentials credentials;
    public Library Library { get; private set; }
    public readonly TorBox Box;
    public readonly Catalog Catalog;
    private readonly Downloader download;
    public AppLock Lock { get; }
    public bool Remembered { get; private set; }

    public Session(Network network, LibraryStore store, ICredentials credentials, Func<string,Task<bool>>? verify = null,
        ILaunchPreference? preference = null)
    {
        this.store = store;
        this.credentials = credentials;
        Lock = new(store.DataDirectory,verify,preference);
        Library = Lock.Locked ? new() : store.Load();
        Box = new(network);
        Catalog = new(network);
        download = new(network);
    }

    public async Task Unlock(CancellationToken ct)
    {
        if (!Lock.Locked) return;
        await Lock.Unlock(ct);
        Library = store.Load();
    }

    private string? key;
    private int generation;
    private int pages = 1;
    private bool closing;
    private readonly CancellationTokenSource lifetime = new();
    public Account? Account { get; private set; }
    public string? AccountIssue { get; private set; }
    public bool Connecting { get; private set; }
    public bool Refreshing { get; private set; }
    public bool More { get; private set; }
    public string? CloudIssue { get; private set; }
    public IReadOnlyList<CloudItem> Items { get; private set; } = [];
    public IEnumerable<Transfer> Jobs => Library.Transfers.Where(t => t.Origin == null || t.Origin.User == Account?.Id);
    public IEnumerable<Pending> Tracked => Library.Pending.Where(t => t.User == Account?.Id);
    public bool IsTitleSearch(string input) => Source.IsSearch(input,key);
    public int Active => Jobs.Count(t => t.IsActive) + Tracked.Count(p => p.Automatic);
    public event Action? Changed;
    public event Action<string>? Notification;
    public event Action<Transfer>? ProgressChanged;

    public bool Save(bool notify = true)
    {
        if (Lock.Locked) return false;
        bool saved = false;
        try { store.Save(Library); saved = true; }
        catch { Notification?.Invoke("Spool couldn’t save your library. Check your application data folder and disk space."); }
        if (notify && !closing) Changed?.Invoke();
        return saved;
    }
    public void Bookmark(Film film)
    {
        if (Library.Watchlist.RemoveAll(f => f.Key == film.Key) == 0) Library.Watchlist.Insert(0,film);
        Save();
    }
    public bool RemoveFromLibrary(LibraryRemoval target, Action<string>? recycle = null)
    {
        if (Lock.Locked || closing) return false;
        var ids = target.Movies.Select(m => m.Id).ToHashSet();
        var current = Library.Movies.Where(m => ids.Contains(m.Id)).ToArray();
        if (ids.Count == 0 || ids.Count != target.Movies.Count || current.Length != ids.Count ||
            !current.ToHashSet().SetEquals(target.Movies))
        {
            Notification?.Invoke("The library changed. Review the selection and try again.");
            return false;
        }

        string? problem = null;
        if (recycle != null)
        {
            if (!target.CanRecycle || !Save(false)) return false;
            foreach (var file in target.Files) file.Verify();
            var moved = new HashSet<Guid>();
            try
            {
                foreach (var file in target.Files)
                {
                    file.Recycle(recycle);
                    moved.Add(file.Movie.Id);
                }
            }
            catch (Exception ex) when (moved.Count > 0)
            {
                // A system cancellation or failure must stop the batch. Only
                // forget files that have already left their original paths.
                ids = moved;
                var cause = ex is OperationCanceledException ? "Cancelled." : "Couldn’t move a file to the Recycle Bin.";
                problem = $"{cause} Removed {moved.Count} of {target.Movies.Count} videos. The rest are still in your library.";
            }
        }

        var movies = Library.Movies.ToArray();
        var queue = Library.PlayQueue.ToArray();
        Library.Movies.RemoveAll(m => ids.Contains(m.Id));
        Library.PlayQueue.RemoveAll(ids.Contains);
        var saved = Save(false);
        if (!saved && recycle == null)
        {
            Library.Movies.Clear();
            Library.Movies.AddRange(movies);
            Library.PlayQueue.Clear();
            Library.PlayQueue.AddRange(queue);
        }
        else if (!saved) Notification?.Invoke("Windows removed files, but Spool couldn’t save your library. Check disk space and permissions.");
        else if (problem != null) Notification?.Invoke(problem);
        Changed?.Invoke();
        return saved && problem == null;
    }
    public async Task Start()
    {
        if (Lock.Locked || closing) return;
        if (store.Warning != null) Notification?.Invoke(store.Warning);
        Pump();
        try
        {
            string? token;
            try { token = credentials.Load(); }
            catch
            {
                Remembered = true;
                throw new UserError("Windows couldn’t open the saved key. Remove the saved login or reconnect TorBox.");
            }
            Remembered = token != null;
            if (token != null) await ConnectCore(token,lifetime.Token,remember:true,restore:true);
        }
        catch (Exception ex)
        {
            AccountIssue = ex is UserError or HttpRequestException or OperationCanceledException ? UserError.Explain(ex)
                : "Spool couldn’t open the saved TorBox key. Reconnect this account.";
            Changed?.Invoke();
        }
    }
    public Task Connect(string token, CancellationToken ct, bool remember) =>
        ConnectCore(token,ct,remember,restore:false);

    private async Task ConnectCore(string token, CancellationToken ct, bool remember, bool restore)
    {
        if (Lock.Locked || closing) throw new UserError("Unlock Spool before connecting.");
        if (Connecting) throw new UserError("A sign-in is already in progress.");
        Connecting = true;
        Changed?.Invoke();
        int current = generation;
        try
        {
            token = token.Trim();
            var profile = await Box.Verify(token,ct);
            ct.ThrowIfCancellationRequested();
            if (current != generation || closing) return;
            if (!restore) StoreLogin(token,remember);
            ClearAccount();
            Account = profile;
            key = token;
            Pump();
            _ = Refresh();
        }
        finally { Connecting = false; Changed?.Invoke(); }
    }
    private void StoreLogin(string token, bool remember)
    {
        try
        {
            if (remember) credentials.Save(token);
            else if (Remembered) credentials.Forget();
            Remembered = remember;
        }
        catch
        {
            throw new UserError(remember ? "Windows couldn’t protect this key. Try connecting for this session only."
                : "Windows couldn’t remove the saved key. Check permissions for your local app data and try again.");
        }
    }
    public void SetRemembered(bool remember)
    {
        if (key == null || Remembered == remember || Connecting) return;
        StoreLogin(key,remember);
        Changed?.Invoke();
    }
    public void Disconnect()
    {
        if (Lock.Locked) return;
        StoreLogin("",false);
        ClearAccount();
        Save();
    }
    private void ClearAccount()
    {
        generation++;
        deleting.Clear();
        if (Account != null)
            foreach (var t in Jobs.Where(t => t.Origin != null && t.IsActive).ToArray()) PauseInternal(t);
        key = null;
        Account = null;
        Items = [];
        pages = 1;
        More = Refreshing = false;
        CloudIssue = AccountIssue = null;
    }
    private void Expire(Exception error, int current)
    {
        if (current != generation || error is not BoxError { Status:401 }) return;
        ClearAccount();
        AccountIssue = error.Message;
        Save();
        Notification?.Invoke(error.Message);
    }
    public async Task<HashSet<string>> Cached(IEnumerable<Release> releases, CancellationToken ct)
    {
        if (key == null) return [];
        var current = generation;
        try
        {
            var result = await Box.Cached(releases.Select(r => r.Input.Hash).OfType<string>(),key,ct);
            return current == generation ? result : [];
        }
        catch (Exception ex) { Expire(ex,current); throw; }
    }
    public async Task Add(Release release, Selection selection, bool automatic)
    {
        if (Account == null || key == null) throw new UserError("Connect your TorBox account to add this download.");
        int current = generation;
        var user = Account.Id;
        CloudId id;
        try { id = await Box.Add(release.Input,key,lifetime.Token); }
        catch (Exception ex) { Expire(ex,current); throw; }
        if (current != generation || closing) return;
        Track(user,id,release,[selection],automatic);
        await Refresh();
    }
    private void Track(long user, CloudId id, Release release, Selection[] selections, bool automatic)
    {
        if (deleting.Contains(id)) throw new UserError("This TorBox item is being removed. Try adding it again in a moment.");
        var codes = selections.Select(s => s.Episode?.Code).ToHashSet();
        Library.Pending.RemoveAll(p => p.User == user && p.Item == id && codes.Contains(p.Selection.Episode?.Code));
        Library.Pending.InsertRange(0,selections.Select(s => new Pending(user,id,
            s.Film != null ? s.DisplayName : release.Name,s,automatic,DateTimeOffset.UtcNow)));
        if (Items.All(i => i.Id != id)) Items = [new CloudItem(id,release.Name,false,[],TorrentHash:release.Input.Hash),.. Items];
        Save();
    }
    public void StopTracking(CloudId id)
    {
        Library.Pending.RemoveAll(p => p.Item == id && p.User == Account?.Id);
        Save();
    }

    private async Task<(CloudKind Kind,List<CloudItem> Items,Exception? Error)> LoadPages(CloudKind kind, string token, int count)
    {
        List<CloudItem> list = [];
        try
        {
            for (int page=0; page<count; page++)
            {
                var batch = await Box.Page(kind, page*100,token,lifetime.Token);
                list.AddRange(batch);
                if (batch.Length < 100) break;
            }
            return (kind,list,null);
        }
        catch (Exception ex) { return (kind,list,ex); }
    }
    public async Task Refresh(bool older = false)
    {
        if (Refreshing || Account == null || key == null || closing) return;
        int current = generation;
        int revision = cloudRevision;
        string token = key;
        Refreshing = true;
        if (older) pages++;
        Changed?.Invoke();
        try
        {
            var results = await Task.WhenAll(LoadPages(CloudKind.Torrent,token,pages),LoadPages(CloudKind.Web,token,pages));
            if (current != generation || closing) return;
            Dictionary<CloudId,CloudItem> fetched = [];
            string? problem = null;
            More = false;
            foreach (var result in results)
            {
                if (result.Error != null)
                {
                    Expire(result.Error,current);
                    if (current != generation) return;
                    problem ??= UserError.Explain(result.Error);
                    foreach (var item in Items.Where(i => i.Id.Kind == result.Kind)) fetched[item.Id] = item;
                }
                foreach (var item in result.Items) fetched[item.Id] = item;
                More |= result.Items.Count >= pages * 100;
            }
            foreach (var p in Tracked.DistinctBy(p => p.Item).ToArray())
            {
                if (fetched.ContainsKey(p.Item)) continue;
                try { fetched[p.Item] = await Box.Item(p.Item,token,lifetime.Token); }
                catch (BoxError ex) when (ex.Status == 404)
                {
                    var state = (DateTimeOffset.UtcNow - p.Submitted).TotalSeconds < 60 ? "Preparing" : "Not found on TorBox";
                    fetched[p.Item] = new(p.Item,p.Name,false,[],State:state);
                }
                catch (Exception ex)
                {
                    Expire(ex,current);
                    problem ??= UserError.Explain(ex);
                    fetched[p.Item] = Items.FirstOrDefault(i => i.Id == p.Item) ?? new(p.Item,p.Name,false,[]);
                }
                if (current != generation || closing) return;
            }
            // Discard a list started before a successful deletion.
            if (revision != cloudRevision) return;
            var ids = Tracked.Select(p => p.Item).ToHashSet();
            Items = fetched.Values.OrderByDescending(i => ids.Contains(i.Id)).ThenByDescending(i => i.Created).ThenByDescending(i => i.Id.Number).ToArray();
            CloudIssue = problem;
            bool changed = false;
            var selections = Tracked.GroupBy(p => p.Item).ToDictionary(g => g.Key,g => g.Select(p => p.Selection).ToArray());
            foreach (var p in Tracked.Where(p => p.Automatic).ToArray())
            {
                if (deleting.Contains(p.Item) || !fetched.TryGetValue(p.Item,out var item) || (!item.Ready && !item.Stopped)) continue;
                changed = true;
                if (item.Match(p.Selection,selections[p.Item]) is {} file)
                {
                    Enqueue(item,file,p.Selection);
                    Library.Pending.Remove(p);
                }
                else
                {
                    Library.Pending[Library.Pending.IndexOf(p)] = p with { Automatic = false };
                    Notification?.Invoke(item.Stopped ? "A TorBox download stopped. Check Downloads." : $"Choose files for {p.Name} in Downloads.");
                }
            }
            if (changed) { Save(false); Pump(); }
        }
        finally
        {
            if (current == generation) { Refreshing = false; Changed?.Invoke(); }
        }
    }

    public Movie? Saved(CloudItem item, CloudFile file) => Account == null ? null :
        Library.Movies.FirstOrDefault(m => m.Origin == new RemoteFile(Account.Id,item.Id,file.Id) && File.Exists(m.Path));
    public bool Queued(CloudItem item, CloudFile file) => Account != null && Jobs.Any(t => t.Origin == new RemoteFile(Account.Id,item.Id,file.Id));
    private void Enqueue(CloudItem item, CloudFile file, Selection selection)
    {
        if (Account == null || !item.Ready || !file.Savable || !item.Files.Contains(file) || Queued(item,file) || Saved(item,file) != null) return;
        Library.Transfers.Add(new() { Origin = new(Account.Id,item.Id,file.Id), Filename = file.Filename, Size = file.Size,
            Total = file.Size, Folder = Library.Folder, Selection = selection });
    }
    public void SaveFiles(CloudItem item, CloudFile[] files)
    {
        if (!item.Ready || files.Length == 0 || Account == null || deleting.Contains(item.Id) ||
            !Items.Any(i => i.Id == item.Id && i.Ready && i.Files.SequenceEqual(item.Files))) return;
        var records = Tracked.Where(p => p.Item == item.Id).ToArray();
        foreach (var file in files)
        {
            var found = Episode.Parse(file.Name);
            var choice = records.FirstOrDefault(p => p.Selection.Episode?.Code == found?.Code)?.Selection ??
                         records.FirstOrDefault()?.Selection ?? new Selection();
            if (found != null && choice.Film?.Kind == Kind.Series) choice = choice with { Episode = found };
            else if (files.Count(f => f.Playable) > 1) choice = new();
            Enqueue(item,file,choice);
        }
        StopTracking(item.Id);
        Pump();
    }

    public void SavePublic(Release release, Selection selection)
    {
        if (!release.Input.PublicVideo) throw new UserError("Send this link to TorBox to download it.");
        var uri = new Uri(release.Input.Value);
        if (Library.Transfers.Any(t => t.PublicSource == uri)) throw new UserError("This video is already in Downloads.");
        var filename = Media.Clean(release.Filename ?? uri.LocalPath);
        if (!Media.Video(filename)) throw new UserError("Choose a video file.");
        Library.Transfers.Add(new() { PublicSource = uri, Filename = filename, Folder = Library.Folder, Size = release.Bytes,
            Total = release.Bytes, Selection = selection });
        Save();
        Pump();
    }
}
