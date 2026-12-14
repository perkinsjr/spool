using Spool;
using System.Runtime.InteropServices;

Console.WriteLine($"Spool tests on {RuntimeInformation.OSDescription} {RuntimeInformation.ProcessArchitecture}");
var folder = Path.Combine(Path.GetTempPath(),"SpoolTests-" + Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(folder);
try
{
    if (OperatingSystem.IsWindows())
    {
        var store = new WindowsCredentials(folder);
        store.Save("fixture-only-key");
        if (store.Load() != "fixture-only-key" || File.ReadAllBytes(Path.Combine(folder,"TorBox.bin")).AsSpan().IndexOf("fixture-only-key"u8) >= 0)
            throw new Exception("Credential protection failed");
        store.Forget();
        if (store.Load() != null) throw new Exception("Credential removal failed");
        Console.WriteLine("PASS  Windows DPAPI save, load and forget");
    }
    Offline.Run(folder);
    if (args.Contains("--cdn")) await Live.Cdn(folder);
    if (args.Contains("--live")) await Live.Providers(folder);
    Console.WriteLine("All selected tests passed.");
    return 0;
}
catch (Exception e)
{
    Console.Error.WriteLine($"FAIL {e.GetType().Name}   {UserError.Explain(e)}\n{e.StackTrace}");
    return 1;
}
finally { Directory.Delete(folder,true); }
