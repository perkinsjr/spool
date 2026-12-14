using System.Collections.Concurrent;
using System.Net;

// The simulated index returns a cached pack, competing single episodes, a partial
// season at a different quality and one failed lookup. No requests leave this handler.
internal sealed class SeasonFixture : HttpMessageHandler
{
    public const string Cold = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    public const string Single = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    public const string Low = "cccccccccccccccccccccccccccccccccccccccc";
    public readonly ConcurrentQueue<string> Lookups = new();
    public readonly ConcurrentQueue<string> Creates = new();
    public readonly MockTorBox Box = new();
    private readonly HttpMessageInvoker inner;
    public bool Expired, FailCache, ExistingPack;
    public int DelayMs, Peak;
    private int active;
    public SeasonFixture() => inner = new(Box);
    protected override void Dispose(bool disposing)
    {
        if (disposing) inner.Dispose();
        base.Dispose(disposing);
    }
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        var uri = request.RequestUri!;
        if (uri.Host != "api.torbox.app" && request.Headers.Authorization != null)
            throw new Exception("Unexpected authorization outside TorBox");
        if (uri.Host == "v3-cinemeta.strem.io")
        {
            if (!uri.AbsolutePath.StartsWith("/meta/")) return MockTorBox.Json(new { metas=Array.Empty<object>() });
            return MockTorBox.Json(new { meta = new { id="tt123", name="Fixture series", videos =
                Enumerable.Range(1,6).Select(i => new { season=1, episode=i, name=$"Episode {i}" })
                    .Append(new { season=2, episode=1, name="Other season" }) } });
        }
        if (uri.Host == "torrentio.strem.fun")
        {
            var id = uri.Segments.Last().Split('.')[0];
            Lookups.Enqueue(id);
            var n = int.Parse(id.Split(':').Last());
            int current = Interlocked.Increment(ref active);
            Peak = Math.Max(current,Peak);
            try { if (DelayMs > 0) await Task.Delay(DelayMs,ct); }
            finally { Interlocked.Decrement(ref active); }
            object Source(string hash,string quality,int seeders = 2) => new { infoHash=hash,name=quality,
                title=$"Spool season\n👤 {seeders}",behaviorHints=new { filename=$"Spool S01E{n:D2}.mp4" } };
            if (n == 4) return new(HttpStatusCode.ServiceUnavailable);
            object[] streams = n switch
            {
                1 => [Source(Single,"1080p",99), Source(MockTorBox.Hash,"1080p")],
                2 => [Source(Cold,"1080p",90), Source(MockTorBox.Hash,"1080p")],
                3 => [Source(Cold,"1080p"), Source(Low,"720p")],
                _ => []
            };
            return MockTorBox.Json(new { streams });
        }
        if (uri.Host == "api.torbox.app")
        {
            if (uri.AbsolutePath.EndsWith("/checkcached"))
            {
                if (FailCache) return MockTorBox.Json(new { success=false,error="CACHE_ERROR" },503);
                var hashes = System.Web.HttpUtility.ParseQueryString(uri.Query)["hash"]!.Split(',');
                if (hashes.Distinct().Count()!=hashes.Length) throw new Exception("Duplicate hashes");
                return MockTorBox.Ok(new[] { MockTorBox.Hash,Single.ToUpperInvariant(),Low }.Select(h => new { hash=h }));
            }
            if (uri.AbsolutePath.EndsWith("/createtorrent"))
            {
                var form = await request.Content!.ReadAsStringAsync(ct);
                Creates.Enqueue(form);
                if (Expired) return MockTorBox.Json(new { success=false,error="DOWNLOAD_NOT_CACHED" },404);
                if (form.Contains(Cold)) return MockTorBox.Ok(new { torrent_id=99 });
            }
            if (uri.AbsolutePath.EndsWith("/myitem") && uri.Query.Contains("id=99"))
                return MockTorBox.Ok(new { id=99, name="Third",download_present=false });
            if (ExistingPack && uri.AbsolutePath.EndsWith("/torrents/mylist"))
                return MockTorBox.Ok(new[] { new { id=42, name="Ready pack", hash=MockTorBox.Hash, download_present=true,
                    files=new[] { new { id=1,name="Spool S01E01.mp4",size=Box.Video.Length },
                                  new { id=2,name="Spool S01E02.mp4",size=Box.Video.Length } } } });
        }
        if (uri.Host.StartsWith("images.")) return new(HttpStatusCode.NotFound);
        return await inner.SendAsync(request,ct);
    }
}
