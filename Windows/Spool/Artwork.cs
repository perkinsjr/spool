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

    // Redrawing a page should not flash placeholders for images we just decoded.
    // Keep a small pixel budget. Detached controls may still own a previous image.
    private readonly Dictionary<(string Url,int Width),Bitmap> images = [];
    private readonly Queue<(string Url,int Width)> recent = [];
    private long pixels;
    private void Remember((string Url,int Width) key,Bitmap image)
    {
        if (!images.TryAdd(key,image)) return;
        recent.Enqueue(key);
        pixels += (long)image.PixelSize.Width * image.PixelSize.Height;
        while (pixels > 12_000_000 && recent.TryDequeue(out var previous))
            if (images.Remove(previous,out var old)) pixels -= (long)old.PixelSize.Width * old.PixelSize.Height;
    }
    public Border Picture(string? url, double corner = 11, bool wide = false, int? pixelWidth = null, string? fallback = null)
    {
        var view = new Image { Stretch=Stretch.UniformToFill, ClipToBounds=true };
        var hint = Stack(14,IconOf("movies",22,Brush("#99FFFFFF")).Centered());
        string shade="#20232C";
        if (!string.IsNullOrWhiteSpace(fallback))
        {
            string[] colors=["#593830","#2D5168","#453F6A","#265749","#642F49","#563D6B","#5F4D29"];
            int index = 0;
            foreach (var ch in fallback) index=(index*31+ch)%colors.Length;
            shade=colors[index];
            if (!wide)
            {
                var name = Txt(fallback,16,Ink,SemiBold,true,4);
                name.TextAlignment=TextAlignment.Center;
                hint.Children.Add(name);
            }
        }
        Control placeholder=hint.Centered().MarginOf(10,0,10,0);
        if (wide)
        {
            var mark=Logo();
            mark.Opacity=0.17;
            mark.Width=mark.Height=pixelWidth == null ? 212 : 74;
            mark.RenderTransform=new RotateTransform(-9);
            placeholder=Columns("*,2*",0,new Border(),mark.Centered());
            if (string.IsNullOrWhiteSpace(fallback)) shade="#3A241F";
        }
        var content = Box(Layers(placeholder,view),
            Gradient((0,"#16181F"),(1,shade)),0,corner,corner>0 ? Hairline : null);
        content.ClipToBounds = true;
        if (url == null) return content;
        var width = pixelWidth ?? (wide ? 1600 : 340);
        if (images.TryGetValue((url,width),out var hit))
        {
            view.Source=hit;
            return content;
        }
        CancellationTokenSource? request = null;
        view.AttachedToVisualTree += async (_,_) =>
        {
            if (view.Source != null) return;
            using var current = request = new CancellationTokenSource();
            try
            {
                var image = await Load(url,width,current.Token);
                if (current.IsCancellationRequested) image.Dispose();
                else { Remember((url,width),image); view.Source=image; }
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
