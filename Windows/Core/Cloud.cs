using System.Text.Json;
using System.Text.RegularExpressions;

namespace Spool;

public enum CloudKind { Torrent, Web }
public record Account(long Id, string Email);
public record CloudId(CloudKind Kind, long Number);
public record RemoteFile(long User, CloudId Item, long File);
public record CloudFile(long Id, string Name, long Size, bool Infected = false)
{
    public string Filename => Media.Clean(Name);
    public bool Playable => !Infected && Media.Video(Filename);
    public bool Savable => Playable || (!Infected && Media.Subtitle(Filename));
    public bool Extra => Regex.IsMatch(Name,@"(?:^|[ ./_\\-])(sample|trailer|extras?|featurettes?)(?:[ ./_\\-]|$)",RegexOptions.IgnoreCase);
}

public sealed record CloudItem(CloudId Id, string Name, bool Available, CloudFile[] Files,
    long Size = 0, string Created = "", double Progress = 0, long Speed = 0, string State = "Preparing", bool Restricted = false,
    string? TorrentHash = null)
{
    public bool Ready => Available && !Restricted && Files.Length > 0;
    public bool Stopped => Restricted || (!Ready && State.Trim().ToLowerInvariant() is
        "failed" or "error" or "errored" or "expired" or "deleted" or "canceled" or "cancelled" or "not found on torbox");
    public string Status => Restricted ? "Restricted by TorBox" : Ready ? "Ready" : Available && !Stopped ? "Processing files"
        : State.Length == 0 ? "Preparing" : char.ToUpperInvariant(State[0]) + State[1..].Replace('_',' ');

    public CloudFile? Match(Selection selection, Selection[]? selections = null)
    {
        if (!Ready) return null;
        var valid = Files.Where(f => f.Playable && !f.Extra).ToArray();
        bool labelled = selection.Episode != null && valid.Any(f => Episode.Parse(f.Name) != null);
        if (labelled)
            valid = valid.Where(f => Episode.Parse(f.Name)?.Code == selection.Episode!.Code).ToArray();
        bool pack = !labelled && selection.Episode != null && selections?.Length > 1;
        if (!pack && valid.Length == 1) return valid[0];
        if (string.IsNullOrWhiteSpace(selection.Filename)) return null;
        if (pack && selections!.Count(s => s.Filename != null &&
            string.Equals(Media.Leaf(s.Filename),Media.Leaf(selection.Filename),StringComparison.OrdinalIgnoreCase)) != 1) return null;
        var named = valid.Where(f => string.Equals(Media.Leaf(f.Name),Media.Leaf(selection.Filename),StringComparison.OrdinalIgnoreCase)).ToArray();
        return named.Length == 1 ? named[0] : null;
    }

    internal static CloudItem Parse(CloudKind kind, JsonElement raw, string key)
    {
        string Safe(string value, string fallback) => Source.PrivateText(value,key) ? fallback : value;
        CloudFile FileEntry(JsonElement file)
        {
            long number = file.Number("id")!.Value;
            string name = file.Text("name");
            if (Source.PrivateText(name,key))
            {
                var path = name.Split('?', '#')[0];
                var suffix = Media.Video(path) || Media.Subtitle(path) ? "." + Media.Extension(path) : "";
                name = $"File {number}{suffix}";
            }
            return new(number,name,file.Number("size") ?? 0,file.Flag("infected") == true);
        }
        var id = new CloudId(kind,raw.Number("id") ?? throw new UserError("TorBox didn’t return an item ID."));
        var files = raw.Field("files").Array().Where(f => f.Number("id") is >= 0 && f.Text("name") != "")
            .Select(FileEntry).DistinctBy(f => f.Id).ToArray();
        var fallback = $"{kind} {id.Number}";
        return new(id,Safe(raw.Text("name",fallback),fallback),raw.Flag("download_present") ??
            (raw.Flag("cached") == true || raw.Flag("download_finished") == true),files,raw.Number("size") ?? 0,
            Safe(raw.Text("created_at"),""),Math.Clamp(raw.Real("progress"),0,1),(long)Math.Clamp(raw.Real("download_speed"),0,1e15),
            Safe(raw.Text("download_state","Preparing"),"Preparing"),raw.Flag("airlocked") == true,
            kind == CloudKind.Torrent && Source.ValidHash(raw.Text("hash")) ? raw.Text("hash").ToLowerInvariant() : null);
    }
}

public sealed class DeviceGrant
{
    internal string DeviceCode { get; }
    public string Code { get; }
    public int Interval { get; }
    public DateTimeOffset Deadline { get; }
    public Uri VerificationUrl { get; }
    internal DeviceGrant(JsonElement data)
    {
        DeviceCode = data.Text("device_code");
        Code = data.Text("code");
        Interval = (int)Math.Clamp(data.Number("interval") ?? 5,1,120);
        Deadline = DateTimeOffset.UtcNow.AddSeconds(Math.Clamp(data.Number("expires_in") ?? 300,1,3600));
        var url = data.Text("verification_url_complete",data.Text("verification_url"));
        if (Code == "" || DeviceCode == "" || !Uri.TryCreate(url,UriKind.Absolute,out var uri) ||
            !Links.Https(uri) || !uri.IsDefaultPort || uri.Host != "torbox.app")
            throw new UserError("TorBox didn’t return a valid sign-in code. Start a new sign-in.");
        VerificationUrl = uri;
    }
}

public sealed class BoxError(int status, string code, int retry = 0) : UserError(MessageFor(status,code,retry))
{
    public int Status { get; } = status;
    public int Retry { get; } = retry;
    // Retain only the codes that drive retry or sign-in behavior.
    public string Code { get; } = code is "ACTIVE_LIMIT" or "DOWNLOAD_NOT_CACHED" or "DEVICE_CODE_NOT_USED" ? code : "";
    private static string MessageFor(int status, string code, int retry) => code switch
    {
        "DEVICE_CODE_USED" or "DEVICE_CODE_EXPIRED" => "This code has expired. Start a new sign-in.",
        "DEVICE_CODE_DENIED" => "TorBox sign-in was declined.",
        "UNSUPPORTED_SITE" or "INVALID_URL" => "TorBox can’t fetch this link. Use a direct file link or torrent.",
        "DAILY_BANDWIDTH_LIMIT_EXCEEDED" => "Your daily TorBox bandwidth allowance is used up. Try again after it resets.",
        "MONTHLY_LIMIT" or "DOWNLOAD_LIMIT_REACHED" => "You reached your TorBox download limit. Check your plan.",
        "ITEM_NOT_ALLOWED" or "URL_NOT_ALLOWED" => "TorBox doesn’t allow this source.",
        "PLAN_RESTRICTED_FEATURE" => "This action isn’t included in your TorBox plan.",
        "TEMPORARILY_DISABLED" => "TorBox has temporarily disabled this service.",
        "DOWNLOAD_TOO_LARGE" => "This download exceeds your TorBox plan’s file size limit.",
        "ACTIVE_LIMIT" => "Your TorBox download slots are full. Wait for a transfer to finish.",
        "DOWNLOAD_NOT_CACHED" or "DOWNLOAD_NOT_FINISHED" => "This file isn’t ready on TorBox yet.",
        "INVALID_MAGNET" or "INVALID_TORRENT" or "BOZO_TORRENT" => "TorBox couldn’t read this torrent. Try another source.",
        "DOWNLOAD_ALREADY_EXISTS" or "ALREADY_EXISTS" or "DUPLICATE_DOWNLOAD" => "Already in your TorBox account. Open Downloads to select its files.",
        "COOLDOWN_LIMIT" or "COOLDOWN_ACTIVE" => "Your TorBox account is on cooldown. Try again later.",
        _ => status switch
        {
            401 => "Your TorBox key is invalid or expired. Reconnect your account.",
            403 => "TorBox denied this request. Check your account and plan.",
            404 => "TorBox couldn’t find this item. It may have expired.",
            429 => $"TorBox is limiting requests. Retry in {retry} seconds.",
            >= 500 => "TorBox is temporarily unavailable. Try again later.",
            _ => $"TorBox couldn’t complete the request (HTTP {status})."
        }
    };
}
