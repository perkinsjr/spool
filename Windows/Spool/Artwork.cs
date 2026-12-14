using Avalonia.Media.Imaging;
using System.Security.Cryptography;
using System.Text;

namespace Spool;

internal sealed class Artwork(Network network, string directory)
{
    private readonly SemaphoreSlim slots = new(6);
    private string Folder => Path.Combine(directory,"Artwork");

    public void Prune()
    {
        _ = Task.Run(() =>
        {
            try
            {
                if (!Directory.Exists(Folder)) return;
                long size = 0;
                foreach (var file in new DirectoryInfo(Folder).GetFiles("*.img").OrderByDescending(f => f.LastWriteTimeUtc))
                {
                    size += file.Length;
                    if (size > 150_000_000 || file.LastWriteTimeUtc < DateTime.UtcNow.AddDays(-30)) file.Delete();
                }
            }
            catch { /* Cached images are optional. */ }
        });
    }

    public Control Picture(string? url, double corner = 9, bool wide = false)
    {
        var view = new Image { Stretch=Stretch.UniformToFill, ClipToBounds=true };
        var content = Box(Layers(IconOf(wide ? "play" : "movies",wide ? 28 : 22,Brush("#505058")).Centered(), view),
            Gradient((0,"#222227"),(1,"#2B2B32")),0,corner);
        content.ClipToBounds = true;
        if (url == null) return content;
        CancellationTokenSource? request = null;
        view.AttachedToVisualTree += async (_,_) =>
        {
            if (view.Source != null) return;
            using var current = request = new CancellationTokenSource();
            try
            {
                var image = await Load(url,wide ? 1600 : 340,current.Token);
                if (current.IsCancellationRequested) image.Dispose();
                else view.Source = image;
            }
            catch { /* Keep the placeholder when art is unavailable. */ }
            finally { if (request == current) request = null; }
        };
        view.DetachedFromVisualTree += (_,_) => request?.Cancel();
        return content;
    }
    private async Task<Bitmap> Load(string url, int width, CancellationToken ct)
    {
        var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(url)));
        var path = Path.Combine(Folder,key + ".img");
        await slots.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            byte[]? bytes = null;
            try { if (File.Exists(path)) bytes = await File.ReadAllBytesAsync(path,ct).ConfigureAwait(false); }
            catch (IOException) { }
            bool fresh = bytes == null;
            bytes ??= await network.Resource(new Uri(url),ct,8*1024*1024).ConfigureAwait(false);
            Bitmap image;
            try
            {
                image = await Task.Run(() =>
                {
                    using var data = new MemoryStream(bytes);
                    return Bitmap.DecodeToWidth(data,width,BitmapInterpolationMode.HighQuality);
                },ct).ConfigureAwait(false);
            }
            catch
            {
                if (!fresh && !ct.IsCancellationRequested) File.Delete(path);
                throw;
            }
            if (fresh)
            {
                try
                {
                    Directory.CreateDirectory(Folder);
                    await File.WriteAllBytesAsync(path,bytes).ConfigureAwait(false);
                }
                catch { }
            }
            return image;
        }
        finally { slots.Release(); }
    }
}
