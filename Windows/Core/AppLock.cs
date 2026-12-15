namespace Spool;

public interface ILaunchPreference
{
    bool Enabled { get; set; }
}

// Keep the opt-in separate from Library.json. Recovering a corrupt library
// must not turn off the launch prompt. This file contains no account data.
public sealed class AppLock
{
    private readonly string marker;
    private readonly Func<string,Task<bool>>? verify;
    private readonly ILaunchPreference? preference;
    public bool Enabled { get; private set; }
    public bool Locked { get; private set; }
    public bool Verifying { get; private set; }

    public AppLock(string directory, Func<string,Task<bool>>? verify, ILaunchPreference? preference = null)
    {
        marker = Path.Combine(directory,"AppLock");
        this.verify = verify;
        this.preference = preference;
        Enabled = Locked = RequiresUnlock();
    }

    private bool RequiresUnlock()
    {
        try { File.GetAttributes(marker); return true; }
        catch (FileNotFoundException) { }
        catch (DirectoryNotFoundException) { }
        catch (Exception e) when (e is UnauthorizedAccessException or IOException) { return true; }
        try { return preference?.Enabled == true; }
        catch { return true; }
    }

    private async Task Confirm(string reason, CancellationToken ct)
    {
        if (Verifying) throw new UserError("A Windows Hello check is already in progress.");
        if (verify == null) throw new UserError("Windows Hello is unavailable.");
        Verifying = true;
        try
        {
            bool verified = await verify(reason);
            ct.ThrowIfCancellationRequested();
            if (!verified) throw new UserError("Windows Hello didn’t verify your identity. Try again.");
        }
        finally { Verifying = false; }
    }

    internal async Task Unlock(CancellationToken ct)
    {
        if (!Locked) return;
        await Confirm("Unlock Spool",ct);
        Locked = false;
    }

    public async Task SetEnabled(bool enabled, CancellationToken ct)
    {
        if (Locked) throw new UserError("Unlock Spool to change the app lock.");
        if (Enabled == enabled) return;
        await Confirm(enabled ? "Lock Spool on launch" : "Turn off the Spool app lock",ct);
        try
        {
            if (preference != null) preference.Enabled = enabled;
            if (enabled) LibraryStore.AtomicWrite(marker,"1"u8.ToArray());
            else File.Delete(marker);
            Enabled = enabled;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            Enabled = RequiresUnlock();
            throw new UserError("Spool couldn’t save all lock settings. Check permissions for your Windows profile.");
        }
    }
}
