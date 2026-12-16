namespace Spool;

public sealed partial class Session
{
    private readonly HashSet<CloudId> deleting = [];
    private int cloudRevision;
    public bool Deleting(CloudId id) => deleting.Contains(id);
    public bool HasTransfers(CloudId id) => Jobs.Any(t => t.Origin?.Item == id);

    public bool AutoDeleteFromTorBox
    {
        get => Account != null && Library.AutoDeleteUsers.Contains(Account.Id);
        set
        {
            if (Account == null) return;
            if (value) Library.AutoDeleteUsers.Add(Account.Id);
            else Library.AutoDeleteUsers.Remove(Account.Id);
            if (!Save(false) && value) Library.AutoDeleteUsers.Remove(Account.Id);
        }
    }

    public Task DeleteFromTorBox(CloudItem item, Account account)
    {
        // A confirmation opened before a reconnect cannot authorize a new session.
        if (!ReferenceEquals(account,Account) || !Items.Any(i =>
                i.Id == item.Id && i.Name == item.Name && i.Created == item.Created)) return Task.CompletedTask;
        if (HasTransfers(item.Id))
        {
            Notification?.Invoke("Finish or cancel this item’s transfers in Downloads → To PC before deleting it from TorBox.");
            return Task.CompletedTask;
        }
        return RemoveFromTorBox(item.Id,null);
    }

    private async Task CleanUpTorBox(Transfer transfer, int current)
    {
        if (current != generation || !AutoDeleteFromTorBox || transfer.Origin is not {} origin ||
            origin.User != Account?.Id || HasTransfers(origin.Item) || Tracked.Any(p => p.Item == origin.Item)) return;
        await RemoveFromTorBox(origin.Item,transfer);
    }

    private bool AllVideosSaved(CloudItem item, Transfer transfer)
    {
        if (!item.Ready || !item.Files.Any(f => f.Id == transfer.Origin?.File &&
            f.Filename == transfer.Filename && f.Size == transfer.Size)) return false;
        var playable = item.Files.Where(f => f.Playable).ToArray();
        var ids = playable.Select(f => f.Id).ToHashSet();
        // A shorter response must never turn a partial season into a complete one.
        var known = Items.FirstOrDefault(i => i.Id == item.Id);
        if (playable.Length == 0 || ids.Count != playable.Length ||
            known?.Files.Any(f => f.Playable && !ids.Contains(f.Id)) == true) return false;
        var main = playable.Where(f => !f.Extra).ToArray();
        var videos = main.Length == 0 ? playable : main;
        // Deleting one TorBox entry removes every episode. Verify earlier saves on disk too.
        return videos.All(file =>
        {
            if (Saved(item,file) is not {} movie || movie.Bytes <= 0 || (file.Size > 0 && file.Size != movie.Bytes)) return false;
            var info = new FileInfo(movie.Path);
            return info.Exists && !info.Attributes.HasFlag(FileAttributes.ReparsePoint) && info.Length == movie.Bytes;
        });
    }

    private async Task RemoveFromTorBox(CloudId id, Transfer? transfer)
    {
        if (closing || key == null || Account == null || !deleting.Add(id)) return;
        int current = generation;
        long user = Account.Id;
        string token = key;
        Changed?.Invoke();
        try
        {
            if (transfer != null)
            {
                var item = await Box.Item(id,token,lifetime.Token);
                if (current != generation || !AutoDeleteFromTorBox || Tracked.Any(p => p.Item == id) ||
                    HasTransfers(id) || !AllVideosSaved(item,transfer)) return;
            }
            await Box.Delete(id,token,lifetime.Token);
            if (current != generation) return;
            cloudRevision++;
            Items = Items.Where(item => item.Id != id).ToArray();
            Library.Pending.RemoveAll(p => p.User == user && p.Item == id);
            Save(false);
            Notification?.Invoke(transfer == null ? "Deleted from TorBox. Local files are unchanged." : "Saved to this PC and deleted from TorBox.");
        }
        catch (Exception ex)
        {
            if (current != generation) return;
            Expire(ex,current);
            string prefix = transfer == null ? "" : "Saved locally. ";
            Notification?.Invoke(prefix + "Couldn’t delete from TorBox. " + UserError.Explain(ex));
        }
        finally
        {
            if (current == generation) { deleting.Remove(id); Changed?.Invoke(); }
        }
    }
}
