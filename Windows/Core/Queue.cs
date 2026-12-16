namespace Spool;

public sealed partial class Session
{
    private sealed class Running : IDisposable
    {
        public CancellationTokenSource Cancellation { get; } = new();
        public Task Completed { get; set; } = Task.CompletedTask;
        public void Dispose() => Cancellation.Dispose();
    }
    private readonly Dictionary<Guid,Running> running = [];

    public async Task CheckLink(Transfer job, CancellationToken ct)
    {
        if (key == null || job.Origin == null || job.IsActive || !Jobs.Contains(job))
            throw new UserError("Pause a TorBox transfer before checking its link.");
        int current = generation;
        try
        {
            var link = await Box.Link(job.Origin,key,ct);
            if (current != generation) return;
            await download.Check(link,job.Size,ct);
            if (current != generation || job.IsActive || !Jobs.Contains(job)) return;
            job.Phase = Phase.Paused;
            job.Error = null;
            Save();
        }
        catch (Exception ex) { Expire(ex,current); throw; }
    }

    private void Pump()
    {
        if (closing) return;
        foreach (var t in Jobs.Where(t => t.Phase == Phase.Queued && !running.ContainsKey(t.Id)).ToArray())
        {
            if (running.Count >= 2) break;
            t.Phase = Phase.Saving;
            t.Error = null;
            var active = new Running();
            running.Add(t.Id,active);
            active.Completed = Run(t,active);
        }
        if (running.Count > 0) Save();
    }
    private async Task Run(Transfer t, Running active)
    {
        var ct = active.Cancellation.Token;
        int current = generation;
        bool completed = false;
        try
        {
            await Task.Yield();
            ct.ThrowIfCancellationRequested();
            Uri uri;
            if (t.Origin != null && t.Origin.User == Account?.Id && key != null)
                uri = await Box.Link(t.Origin,key,ct);
            else if (t.Origin == null && t.PublicSource != null) uri = t.PublicSource;
            else throw new UserError("Connect the TorBox account that owns this file.");
            ct.ThrowIfCancellationRequested();
            var progress = new Progress<CopyProgress>(p =>
            {
                if (!ct.IsCancellationRequested && running.GetValueOrDefault(t.Id) == active)
                {
                    (t.Received,t.Total,t.Speed) = (p.Received,p.Total,p.Speed);
                    ProgressChanged?.Invoke(t);
                }
            });
            var path = await download.Save(uri,t,progress,ct);
            Library.Transfers.Remove(t);
            if (Media.Video(path))
            {
                var movie = Library.Import(path,t.Selection,t.Origin);
                Notification?.Invoke($"Saved {movie.Name} to On This PC.");
            }
            else Notification?.Invoke($"Saved {Path.GetFileName(path)} to your download folder.");
            completed = !ct.IsCancellationRequested && t.Phase == Phase.Saving && !t.KeepOnTorBox;
        }
        catch (Exception ex)
        {
            if (!ct.IsCancellationRequested)
            {
                Expire(ex,current);
                if (!ct.IsCancellationRequested)
                {
                    t.Phase = Phase.Failed;
                    t.Error = UserError.Explain(ex);
                }
            }
        }
        finally
        {
            running.Remove(t.Id);
            active.Dispose();
            t.Speed = 0;
            if (!Library.Transfers.Contains(t)) DeletePartial(t);
            else
            {
                try { t.Received = File.Exists(t.Partial) ? new FileInfo(t.Partial).Length : 0; }
                catch { t.Received = 0; }
            }
            bool persisted = Save();
            Pump();
            if (completed && persisted && t.Origin != null) await CleanUpTorBox(t,current);
        }
    }
    private void DeletePartial(Transfer job)
    {
        try { if (File.Exists(job.Partial)) File.Delete(job.Partial); }
        catch { Notification?.Invoke("The partial file is still in your download folder. Check its permissions."); }
    }
    private void PauseInternal(Transfer job)
    {
        job.Phase = Phase.Paused;
        running.GetValueOrDefault(job.Id)?.Cancellation.Cancel();
    }
    public void Pause(Transfer job)
    {
        if (!Jobs.Contains(job)) return;
        PauseInternal(job);
        Save();
    }
    public void Resume(Transfer job)
    {
        if (!Jobs.Contains(job) || job.IsActive) return;
        job.Phase = Phase.Queued;
        job.Error = null;
        Save();
        Pump();
    }
    public void Cancel(Transfer job)
    {
        if (!Jobs.Contains(job)) return;
        if (job.Origin is {} origin)
            foreach (var sibling in Jobs.Where(t => t.Origin?.Item == origin.Item)) sibling.KeepOnTorBox = true;
        Library.Transfers.Remove(job);
        if (running.TryGetValue(job.Id,out var attempt)) attempt.Cancellation.Cancel();
        else DeletePartial(job);
        Save();
    }
    public async Task Shutdown()
    {
        closing = true;
        key = null;
        Account = null;
        Items = [];
        generation++;
        lifetime.Cancel();
        var attempts = running.Values.ToArray();
        foreach (var active in attempts) active.Cancellation.Cancel();
        await Task.WhenAll(attempts.Select(a => a.Completed));
        Save(false);
    }
}
