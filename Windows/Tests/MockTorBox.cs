using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using Spool;

// Only used by the two test executables. A request to an unrecognized host fails closed.
internal sealed class MockTorBox : HttpMessageHandler
{
    public const string Token = "test-token-do-not-persist";
    public const string Other = "another-test-token";
    public const string Hash = "0123456789abcdef0123456789abcdef01234567";
    public byte[] Video = Enumerable.Range(0,65537).Select(i => (byte)(i%251)).ToArray();
    public static readonly byte[] Subtitles = "1\n00:00:00,000 --> 00:00:01,400\nSample\n"u8.ToArray();
    public bool FailFirst = false, FailAccount = false, EmptyList = false, AllowPublic = false;
    public int DelayMs = 0, LinksIssued, Checks, ApiCalls, MediaCalls, FileAdds, MagnetAdds, WebAdds, MaxParallel;
    public int Limit = 0;
    public long ResumeOffset;
    public bool SlowFiles = false;
    private int active;
    public readonly ConcurrentQueue<string> Errors = new();
    public readonly ConcurrentQueue<CloudId> Deletes = new();
    private readonly ConcurrentDictionary<CloudId,bool> removed = new();
    public bool RefuseDelete = false;
    public bool IncompleteLookup = false;
    public int ItemDelay = 0;
    private readonly HttpMessageInvoker publicClient=new(new SocketsHttpHandler { AllowAutoRedirect=false,UseCookies=false });
    protected override void Dispose(bool disposing)
    {
        if (disposing) publicClient.Dispose();
        base.Dispose(disposing);
    }
    public static HttpResponseMessage Json(object obj,int status = 200)
        => new((HttpStatusCode)status) { Content=new StringContent(JsonSerializer.Serialize(obj),System.Text.Encoding.UTF8,"application/json") };
    public static HttpResponseMessage Ok(object data) => Json(new { success=true,data });
    public static HttpResponseMessage Redirect(string value) => new(HttpStatusCode.Found) { Headers={ Location=new Uri(value) } };
    private void Require(bool condition,string reason)
    {
        if (condition) return;
        Errors.Enqueue(reason);
        throw new InvalidOperationException(reason);
    }
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r,CancellationToken ct)
    {
        var uri = r.RequestUri!;
        string path=uri.AbsolutePath, query=uri.Query;
        if (uri.Host == "api.torbox.app")
        {
            Interlocked.Increment(ref ApiCalls);
            Require(uri.Scheme == "https" && path.StartsWith("/v1/api/"),"API host");
            if (DelayMs > 0) await Task.Delay(DelayMs,ct);
            if (Limit > 0)
            {
                var error=Json(new { success=false,error="RATE_LIMIT_EXCEEDED" },429);
                error.Headers.RetryAfter=new(TimeSpan.FromSeconds(Limit));
                return error;
            }
            if (path.EndsWith("/requestdl"))
            {
                Require(r.Headers.Authorization == null && query.Contains("token=" + Token),"Signed URL API token");
                bool web=path.Contains("/webdl/");
                Require(query.Contains(web ? "web_id=" : "torrent_id=") && query.Contains("redirect=false"),"Request parameters");
                var file=System.Web.HttpUtility.ParseQueryString(query)["file_id"] ?? throw new Exception();
                var count=Interlocked.Increment(ref LinksIssued);
                return Ok($"https://edge.tb-cdn.io/files/{file}/{Token}?sig=ABC%2F{count}%2Bxyz&token={Token}");
            }
            if (path.Contains("/device/"))
            {
                if (path.EndsWith("/start")) return Ok(new { code="ABCDEF",device_code="fixture",interval=1,expires_in=45,verification_url="https://torbox.app/verify" });
                Require((await r.Content!.ReadAsStringAsync(ct)).Contains("device_code"),"Device code body");
                return Ok(new { access_token=Token });
            }
            var auth=r.Headers.Authorization;
            if (FailAccount) return Json(new { success=false,error="INVALID_API_TOKEN",detail=Token },401);
            Require(auth?.Scheme == "Bearer" && auth.Parameter is Token or Other,"Bearer only on TorBox API");
            if (path.EndsWith("/user/me")) return Ok(new { id=auth!.Parameter == Other ? 66L : 55L,email="test@example.invalid" });
            if (path is "/v1/api/torrents/controltorrent" or "/v1/api/webdl/controlwebdownload")
            {
                bool web = path.Contains("/webdl/");
                Require(query == "" && r.Method == HttpMethod.Post && r.Content?.Headers.ContentType?.MediaType == "application/json",
                    "Delete must use an authenticated JSON POST");
                var body = JsonSerializer.Deserialize<JsonElement>(await r.Content!.ReadAsStringAsync(ct));
                Require(body.EnumerateObject().Count() == 2 && body.GetProperty("operation").GetString() == "delete",
                    "Delete exactly one item");
                long number = body.GetProperty(web ? "webdl_id" : "torrent_id").GetInt64();
                Require(number == (web ? 43 : 42) && auth!.Parameter == Token,"Correct account, download type and ID");
                var id = new CloudId(web ? CloudKind.Web : CloudKind.Torrent,number);
                Deletes.Enqueue(id);
                if (RefuseDelete) return Json(new { success=false, error="FAILED", detail=Token });
                removed[id] = true;
                return web ? Json(new { success=true }) : Json(new { success=true, data=(object?)null });
            }
            if (path.EndsWith("/createtorrent"))
            {
                var data=await r.Content!.ReadAsStringAsync(ct);
                Require(data.Contains("allow_zip") && data.Contains("false"),"Do not create ZIP on TorBox");
                if (data.Contains("magnet:?xt=")) Interlocked.Increment(ref MagnetAdds);
                else
                {
                    Require(data.Contains("4:info") && data.Contains("application/x-bittorrent"),"Torrent upload");
                    Interlocked.Increment(ref FileAdds);
                }
                return Ok(new { torrent_id=42 });
            }
            if (path.EndsWith("/createwebdownload"))
            {
                Require((await r.Content!.ReadAsStringAsync(ct)).StartsWith("link="),"Direct link form");
                Interlocked.Increment(ref WebAdds);
                return Ok(new { webdownload_id=43 });
            }
            if (path.EndsWith("/checkcached"))
                return Ok(new[] { new { hash=Hash } });
            bool single=path.Contains("/webdl/");
            var item=new
            {
                id=single ? 43 : 42, name=single ? "Big Buck Bunny · Trailer" : "Open film collection",
                size=single ? Video.Length : Video.Length * 2, cached=true,download_finished=true,download_present=true,
                download_state="completed",progress=1,
                files=single ? new object[] { new { id=0,name="Big Buck Bunny.mp4",size=Video.Length } } :
                    [
                        new { id=1,name="Open films/Spool S01E01.mp4",size=Video.Length },
                        new { id=2,name="Open films/Spool S01E02.mp4",size=Video.Length },
                        new { id=3,name="Open films/Spool S01E02.en.srt",size=Subtitles.Length },
                        new { id=4,name="extras/Trailer.mp4",size=Video.Length },
                        new { id=5,name="file.exe",size=100 },
                        new { id=6,name="invalid.mkv",size=40,infected=true }
                    ]
            };
            var cloudId = new CloudId(single ? CloudKind.Web : CloudKind.Torrent,item.id);
            if (path.EndsWith("/myitem"))
            {
                if (ItemDelay > 0) await Task.Delay(ItemDelay,ct);
                if (removed.ContainsKey(cloudId)) return Json(new { success=false, error="NOT_FOUND" },404);
                if (IncompleteLookup) return Ok(new { item.id, item.name, item.download_present, files = item.files.Take(1) });
                return Ok(item);
            }
            if (path.EndsWith("/mylist"))
            {
                Require(query.Contains("files=true") && query.Contains("limit=100") && query.Contains("offset="),"Cloud list parameters");
                if (EmptyList || auth!.Parameter == Other || removed.ContainsKey(cloudId)) return Ok(Array.Empty<object>());
                return Ok(new[] { item });
            }
            Require(false,"Unexpected API request");
        }

        Require(r.Headers.Authorization == null && r.Headers.Referrer == null && !r.Headers.Contains("Cookie"),"Credentials on file redirect");
        if (uri.Host == "edge.tb-cdn.io")
        {
            Require(path.Contains(Token) && query.Contains("sig=ABC%2F") && query.Contains("%2Bxyz"),"Signed query preserved");
            return Redirect("https://mirror.tb-cdn.earth"+path+query);
        }
        if (uri.Host == "mirror.tb-cdn.earth")
        {
            int count=Interlocked.Increment(ref MediaCalls);
            if (FailFirst && count == 1) return new(HttpStatusCode.Forbidden);
            var n=Interlocked.Increment(ref active);
            MaxParallel=Math.Max(MaxParallel,n);
            try
            {
                if (SlowFiles) await Task.Delay(450,ct);
                if (DelayMs > 0) await Task.Delay(DelayMs,ct);
                var data=path.Contains("/files/3/") ? Subtitles : Video;
                var range=r.Headers.Range?.Ranges.FirstOrDefault();
                int start=(int)(range?.From ?? 0),end=(int)(range?.To ?? (data.Length-1));
                if (end == 0) Interlocked.Increment(ref Checks);
                if (start > 0) ResumeOffset=start;
                var content=new ByteArrayContent(data,start,end-start+1);
                if (range != null) content.Headers.ContentRange=new(start,end,data.Length);
                return new(range != null ? HttpStatusCode.PartialContent : HttpStatusCode.OK) { Content=content };
            }
            finally { Interlocked.Decrement(ref active); }
        }
        if (uri.Host == "webtorrent.io") return new(HttpStatusCode.OK) { Content=new ByteArrayContent("d4:infod4:name5:videoee"u8.ToArray()) };
        if (AllowPublic && uri.Scheme == "https" && !uri.OriginalString.Contains(Token) &&
            (uri.Host is "v3-cinemeta.strem.io" or "images.metahub.space" or "torrentio.strem.fun" or "archive.org" or "media.w3.org" ||
             uri.Host.EndsWith(".archive.org") || uri.Host.EndsWith(".strem.io") || uri.Host.EndsWith(".tmdb.org") ||
             uri.Host.EndsWith(".metahub.space") || uri.Host.EndsWith(".stremio.com")))
            return await publicClient.SendAsync(r,ct);
        Require(false,"Unexpected file request");
        throw new InvalidOperationException();
    }
}
