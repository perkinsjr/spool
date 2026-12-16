using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;

namespace Spool;

public sealed class TorBox(Network network)
{
    private const string Api = "https://api.torbox.app/v1/api/";
    private static string Endpoint(CloudKind kind) => kind == CloudKind.Torrent ? "torrents" : "webdl";
    private long retryAfter;

    private async Task<JsonElement> Request(string path, CancellationToken ct, string? key = null, HttpContent? content = null)
    {
        using var req = new HttpRequestMessage(content == null ? HttpMethod.Get : HttpMethod.Post, Api + path) { Content = content };
        var wait = Interlocked.Read(ref retryAfter) - Environment.TickCount64;
        if (wait > 0) throw new BoxError(429,"RATE_LIMIT_EXCEEDED",(int)Math.Ceiling(wait/1000d));
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(content is MultipartContent ? 120 : 35));
        req.Headers.Accept.Add(new("application/json"));
        if (key != null)
        {
            if (key.Length is 0 or > 4096 || key.Any(c => c < 33 || c > 126)) throw new UserError("Check your TorBox API key.");
            req.Headers.Authorization = new("Bearer",key);
        }
        // Never follow API redirects. The token may be in the requestdl query string.
        using var response = await network.Send(req,timeout.Token).ConfigureAwait(false);
        var status = (int)response.StatusCode;
        var delay = 0;
        if (status == 429)
        {
            var retry = response.Headers.RetryAfter;
            double sec = retry?.Delta?.TotalSeconds ?? (retry?.Date - DateTimeOffset.UtcNow)?.TotalSeconds ?? 60;
            delay = (int)Math.Clamp(Math.Ceiling(sec),1,86400);
            Interlocked.Exchange(ref retryAfter,Environment.TickCount64 + delay * 1000L);
        }
        var bytes = await Network.Read(response.Content,32*1024*1024,timeout.Token).ConfigureAwait(false);
        JsonElement root;
        try { root = JsonSerializer.Deserialize<JsonElement>(bytes); }
        catch (JsonException) { throw new BoxError(status,"BAD_RESPONSE",delay); }
        if (!response.IsSuccessStatusCode || root.Flag("success") != true)
            throw new BoxError(status,root.Text("error"),delay);
        return root.Field("data");
    }

    public async Task<DeviceGrant> Start(CancellationToken ct) =>
        new(await Request("user/auth/device/start?app=Spool",ct).ConfigureAwait(false));

    public async Task<string?> Redeem(DeviceGrant grant, CancellationToken ct)
    {
        if (grant.Deadline <= DateTimeOffset.UtcNow) throw new BoxError(400,"DEVICE_CODE_EXPIRED");
        try
        {
            var data = await Request("user/auth/device/token",ct,content:JsonContent.Create(new { device_code = grant.DeviceCode })).ConfigureAwait(false);
            var token = data.Text("access_token");
            return token.Length > 0 ? token : throw new UserError("TorBox didn’t complete sign-in.");
        }
        catch (BoxError e) when (e.Code == "DEVICE_CODE_NOT_USED") { return null; }
    }

    public async Task<Account> Verify(string key, CancellationToken ct)
    {
        var data = await Request("user/me?settings=false&download_stats=false&referral=false",ct,key).ConfigureAwait(false);
        var email = data.Text("email");
        return new(data.Number("id") ?? throw new UserError("TorBox didn’t identify this account."),Source.PrivateText(email,key) ? "" : email);
    }

    public async Task<CloudId> Add(Source input, string key, CancellationToken ct, bool cachedOnly = false)
    {
        if (input.Type == SourceType.Web)
        {
            if (cachedOnly) throw new UserError("Choose a cached torrent.");
            var body = new FormUrlEncodedContent(new Dictionary<string,string> { ["link"] = input.Value });
            var data = await Request("webdl/createwebdownload",ct,key,body).ConfigureAwait(false);
            return new(CloudKind.Web,data.Number("webdownload_id") ?? data.Number("web_id")
                ?? throw new UserError("TorBox accepted the link without an ID. Refresh Downloads to check it."));
        }
        using var form = new MultipartFormDataContent();
        if (input.Type == SourceType.Magnet) form.Add(new StringContent(input.Value),"magnet");
        else
        {
            const int limit = 16*1024*1024;
            byte[] bytes;
            if (input.Local)
            {
                var file = new FileInfo(input.Value);
                if (!file.Exists || file.Length > limit) throw new UserError("Choose a .torrent file smaller than 16 MB.");
                await using var stream = file.OpenRead();
                using var content = new StreamContent(stream);
                bytes = await Network.Read(content,limit,ct).ConfigureAwait(false);
            }
            else bytes = await network.Resource(new(input.Value),ct,limit).ConfigureAwait(false);
            if (bytes.Length < 9 || bytes[0] != 'd' || bytes[^1] != 'e' || bytes.AsSpan().IndexOf("4:info"u8) < 0)
                throw new UserError("This isn’t a valid .torrent file. Check the file or link.");
            var upload = new ByteArrayContent(bytes);
            upload.Headers.ContentType = new MediaTypeHeaderValue("application/x-bittorrent");
            form.Add(upload,"file","media.torrent");
        }
        form.Add(new StringContent("false"),"allow_zip");
        // Availability can change after the cache check. Let TorBox enforce this at creation.
        if (cachedOnly) form.Add(new StringContent("true"),"add_only_if_cached");
        var created = await Request("torrents/createtorrent",ct,key,form).ConfigureAwait(false);
        return new(CloudKind.Torrent,created.Number("torrent_id")
            ?? throw new UserError("TorBox accepted the torrent without an ID. Refresh Downloads to check it."));
    }

    public async Task<CloudItem[]> Page(CloudKind kind, int offset, string key, CancellationToken ct)
    {
        var data = await Request($"{Endpoint(kind)}/mylist?bypass_cache=true&files=true&offset={offset}&limit=100",ct,key).ConfigureAwait(false);
        if (data.ValueKind != JsonValueKind.Array) throw new UserError("TorBox didn’t return its file list.");
        return data.Array().Select(row => CloudItem.Parse(kind,row,key)).ToArray();
    }

    public async Task<CloudItem> Item(CloudId id, string key, CancellationToken ct)
    {
        var row = await Request($"{Endpoint(id.Kind)}/myitem?id={id.Number}&bypass_cache=true&files=true",ct,key).ConfigureAwait(false);
        var item = CloudItem.Parse(id.Kind,row,key);
        return item.Id == id ? item : throw new UserError("TorBox returned a different item. Refresh Downloads.");
    }

    public async Task Delete(CloudId id, string key, CancellationToken ct)
    {
        if (id.Number <= 0) throw new UserError("Refresh TorBox before deleting this item.");
        // Web control takes webdl_id, unlike requestdl. Never issue a bulk operation.
        var (path, body) = id.Kind switch
        {
            CloudKind.Torrent => ("torrents/controltorrent", JsonContent.Create(new { operation = "delete", torrent_id = id.Number })),
            CloudKind.Web => ("webdl/controlwebdownload", JsonContent.Create(new { operation = "delete", webdl_id = id.Number })),
            _ => throw new UserError("Unsupported TorBox download.")
        };
        await Request(path,ct,key,body).ConfigureAwait(false);
    }

    public async Task<HashSet<string>> Cached(IEnumerable<string> hashes, string key, CancellationToken ct)
    {
        var result = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var group in hashes.Where(Source.ValidHash).Distinct().Chunk(80))
        {
            var data = await Request($"torrents/checkcached?hash={string.Join("%2C",group)}&format=list&list_files=false",ct,key).ConfigureAwait(false);
            foreach (var row in data.Array()) if (Source.ValidHash(row.Text("hash"))) result.Add(row.Text("hash"));
        }
        return result;
    }

    public async Task<Uri> Link(RemoteFile file, string key, CancellationToken ct)
    {
        var arg = file.Item.Kind == CloudKind.Torrent ? "torrent_id" : "web_id";
        var data = await Request($"{Endpoint(file.Item.Kind)}/requestdl?token={Uri.EscapeDataString(key)}&{arg}={file.Item.Number}&file_id={file.File}&redirect=false",ct).ConfigureAwait(false);
        if (data.ValueKind != JsonValueKind.String) throw new UserError("TorBox didn’t return a link. Check file availability.");
        return Links.Signed(data.GetString()!);
    }
}
