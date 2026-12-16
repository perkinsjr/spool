using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Spool;

public static class Links
{
    // https://support.torbox.app/en/articles/13181686-accessing-torbox-with-nextdns
    private static readonly string[] Hosts =
        ["torbox.app","tb-cdn.cx","tb-cdn.io","tb-cdn.pw","tb-cdn.sh","tb-cdn.st","tb-cdn.to","tb-cdn.earth"];
    private static bool Under(string host, string root) => host == root || host.EndsWith("." + root, StringComparison.OrdinalIgnoreCase);
    public static bool Https(Uri uri) => uri.IsAbsoluteUri && uri.Scheme == "https" && uri.Host.Length > 0 &&
        uri.UserInfo == "" && !uri.OriginalString.Contains('\\') && !uri.OriginalString.Any(char.IsControl);
    public static bool TorBox(Uri uri) => Https(uri) && uri.IsDefaultPort && uri.Fragment.Length == 0 &&
        uri.Host.Length <= 253 && uri.Host.Split('.').All(s => Regex.IsMatch(s, @"\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z")) &&
        Hosts.Any(h => Under(uri.Host,h));

    public static Uri Signed(string response)
    {
        // The signature can include the API token. Keep the full path and query in memory, including escaped characters.
        var value = response.Trim();
        if (value.StartsWith("http://", StringComparison.OrdinalIgnoreCase))
            value = Regex.Replace("https" + value[4..], @"\A(https://[^/?#:]+):80(?=[/?#]|$)", "$1");
        if (!Uri.TryCreate(value, UriKind.Absolute, out var uri) || !TorBox(uri))
            throw new UserError("The download address isn’t a recognized TorBox HTTPS server. Check your TorBox CDN setting and retry.");
        return uri;
    }
    public static bool PublicHost(Uri uri) => Https(uri) && uri.IsDefaultPort &&
        (Under(uri.Host, "archive.org") || uri.Host == "media.w3.org");
    public static bool PublicVideo(Uri uri) => PublicHost(uri) && uri.Query == "" && uri.Fragment == "" && Media.Video(uri.LocalPath);
}

public sealed class Network : IDisposable
{
    private readonly HttpClient http;
    public Network(HttpMessageHandler? handler = null)
    {
        http = new HttpClient(handler ?? new SocketsHttpHandler
        {
            AllowAutoRedirect = false, UseCookies = false, ConnectTimeout = TimeSpan.FromSeconds(20),
            MaxConnectionsPerServer = 10, PooledConnectionLifetime = TimeSpan.FromMinutes(4),
            MaxResponseDrainSize = 0, AutomaticDecompression = DecompressionMethods.None
        }) { Timeout = Timeout.InfiniteTimeSpan };
        http.DefaultRequestHeaders.UserAgent.ParseAdd("Spool/1.4.0 (Windows)");
    }
    public void Dispose() => http.Dispose();
    internal Task<HttpResponseMessage> Send(HttpRequestMessage message, CancellationToken ct) =>
        http.SendAsync(message, HttpCompletionOption.ResponseHeadersRead, ct);

    public async Task<HttpResponseMessage> Get(Uri uri, Func<Uri,bool> allow, CancellationToken ct, RangeHeaderValue? range = null)
    {
        // Rebuild requests at each hop. Credentials, cookies and referrers must not follow a redirect.
        for (int hop = 0; hop <= 6 && allow(uri); hop++)
        {
            using var req = new HttpRequestMessage(HttpMethod.Get,uri);
            req.Headers.AcceptEncoding.ParseAdd("identity");
            req.Headers.Range = range;
            var response = await Send(req, ct).ConfigureAwait(false);
            if ((int)response.StatusCode is not (301 or 302 or 303 or 307 or 308)) return response;
            using (response)
            {
                var next = response.Headers.Location;
                if (next is null || next.OriginalString.Contains('\\') || next.OriginalString.Any(char.IsControl)) break;
                uri = new Uri(uri, next);
            }
        }
        throw new UserError("Spool blocked an unrecognized file server or redirect. Retry to get a fresh link.");
    }

    public static async Task<byte[]> Read(HttpContent content, int limit, CancellationToken ct)
    {
        if (content.Headers.ContentLength > limit) throw new UserError("The response is too large.");
        await using var stream = await content.ReadAsStreamAsync(ct).ConfigureAwait(false);
        using var buffer = new MemoryStream();
        var block = new byte[32768];
        int count;
        while ((count = await stream.ReadAsync(block,ct).ConfigureAwait(false)) != 0)
        {
            if (buffer.Length + count > limit) throw new UserError("The response is too large.");
            buffer.Write(block,0,count);
        }
        return buffer.ToArray();
    }

    public async Task<byte[]> Resource(Uri uri, CancellationToken ct, int limit = 16*1024*1024)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(35));
        using var response = await Get(uri,Links.Https,timeout.Token).ConfigureAwait(false);
        if (!response.IsSuccessStatusCode) throw new UserError($"The source is unavailable (HTTP {(int)response.StatusCode}). Try again later.");
        return await Read(response.Content,limit,timeout.Token).ConfigureAwait(false);
    }
    public async Task<JsonElement> Json(string url, CancellationToken ct)
    {
        var bytes = await Resource(new Uri(url), ct).ConfigureAwait(false);
        try { return JsonSerializer.Deserialize<JsonElement>(bytes); }
        catch (JsonException) { throw new UserError("The service returned an unexpected response. Try again later."); }
    }
}

internal static class Fields
{
    public static JsonElement Field(this JsonElement obj, string key) =>
        obj.ValueKind == JsonValueKind.Object && obj.TryGetProperty(key, out var result) ? result : default;
    public static string Text(this JsonElement obj, string key, string fallback = "")
    {
        var field = obj.Field(key);
        return field.ValueKind is JsonValueKind.String or JsonValueKind.Number ? field.ToString() : fallback;
    }
    public static long? Number(this JsonElement obj, string key) => long.TryParse(obj.Text(key), out var n) ? n : null;
    public static double Real(this JsonElement obj, string key) =>
        obj.Field(key) is { ValueKind: JsonValueKind.Number } f && f.TryGetDouble(out var n) && double.IsFinite(n) ? n : 0;
    public static bool? Flag(this JsonElement obj, string key) => obj.Field(key).ValueKind switch
        { JsonValueKind.True => true, JsonValueKind.False => false, _ => null };
    public static IEnumerable<JsonElement> Array(this JsonElement obj) =>
        obj.ValueKind == JsonValueKind.Array ? obj.EnumerateArray() : [];
    public static string[] Strings(this JsonElement obj, string key) =>
        obj.Field(key).Array().Where(x => x.ValueKind == JsonValueKind.String).Select(x => x.ToString()).ToArray();
}
