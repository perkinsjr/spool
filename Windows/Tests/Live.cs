using Spool;
using System.Security.Cryptography;
using System.Text.Json;

internal static class Live
{
    private static void Expect(bool ok, string test)
    {
        if (!ok) throw new UserError("Failed " + test);
        Console.WriteLine($"PASS  {test}");
    }
    public static async Task Discovery()
    {
        using var network = new Network();
        var catalog = new Catalog(network);
        var browse = new BrowseState();
        await browse.Refresh(catalog,DateTimeOffset.Now,default);
        Expect(!browse.Status(browse.Calendar.Home).Failed && !browse.Spotlight.SequenceEqual(Film.Spotlight),"Live Spotlight and catalog");
        foreach (var kind in new[]{ Kind.Movie,Kind.Series })
        {
            var feeds = browse.Calendar.Feeds(kind,new(BrowseTab.Releases));
            var fresh = browse.Calendar.NewTitles(browse.Lists(feeds).SelectMany(l => l.Page.Films)).ToArray();
            Expect(fresh.Length > 0,$"{fresh.Length} new {kind} titles");
            var feed = new CatalogFeed(kind,Genre:"Drama",Year:2024);
            var list = new CatalogListing(feed);
            await list.Load(catalog,browse.Now,default);
            int before = list.Page.Count;
            await list.Load(catalog,browse.Now,default,more:true);
            Expect(list.Page.Count > before && list.Page.Films.Length > 0 && list.Page.Films.All(feed.Matches) &&
                list.Page.Films.DistinctBy(f => f.Id).Count()==list.Page.Films.Length,$"2024 drama {kind} pagination and filtering");
        }
        var entries = browse.Lists(browse.Calendar.Feeds(Kind.Series,new(BrowseTab.Aired))).SelectMany(l => l.Page.Episodes);
        var aired = DiscoveryCalendar.RecentlyAired(entries,browse.Now,false).ToArray();
        Expect(aired.Length > 0,$"{aired.Length} aired episodes");
        var latest = aired.First();
        var detail = await catalog.Details(latest.Show,default);
        Expect(detail.Episodes.Any(e => e.Code == latest.Episode.Code),"Latest episode appears in live show details");
    }

    public static async Task Cdn(string folder)
    {
        using var network = new Network();
        var data = await network.Json("https://api.torbox.app/v1/api/speedtest?test_length=short",default);
        var servers = data.GetProperty("data").EnumerateArray().OrderByDescending(s => s.GetProperty("closest").GetBoolean())
            .Select(s => Links.Signed(s.GetProperty("url").GetString()!)).ToArray();
        Expect(servers.Length > 0,$"TorBox recognizes {servers.Length} public file hosts");
        long size = 100 * 1024 * 1024;
        var transfer = new Transfer { Origin = new(1,new(CloudKind.Torrent,1),0), Folder = folder, Filename = "cdn.mp4", Size = size };
        var download = new Downloader(network);
        await download.Check(servers[0],size,default);
        Console.WriteLine("PASS  TorBox one-byte link check");
        await FullAndResume(download,servers[0],transfer,null);
    }
    private static async Task FullAndResume(Downloader download, Uri uri, Transfer job, string? hash)
    {
        var saved = await download.Save(uri,job,null,default);
        var data = await File.ReadAllBytesAsync(saved);
        string actual = Convert.ToHexStringLower(SHA256.HashData(data));
        Expect(data.Length == job.Size && (hash == null || actual == hash),$"{data.Length} bytes, full transfer");
        await File.WriteAllBytesAsync(job.Partial,data.AsMemory(0,data.Length/2));
        var copy = await download.Save(uri,job,null,default);
        Expect(copy != saved && actual == Convert.ToHexStringLower(SHA256.HashData(await File.ReadAllBytesAsync(copy))),
            "Half-file resume, unique filename and matching SHA-256");
    }
    public static async Task Providers(string folder)
    {
        using var network = new Network();
        var catalog = new Catalog(network);
        var films = await catalog.Browse(Kind.Movie,"Big Buck Bunny");
        Expect(films.Any(f => f.Id == Film.OpenFilms[0].Id),"Cinemeta movie search");
        var series = await catalog.Browse(Kind.Series,"Severance");
        Expect(series.Any(f => f.Id == "tt11280740"),"Cinemeta TV search");
        var details = await catalog.Details(Film.Spotlight[1],default);
        Expect(details.Episodes.Any(e => e.Code == "S01E01"),"Season and episode list");
        var releases = await catalog.Releases(Film.OpenFilms[0],null,default);
        Expect(releases.Length > 0 && releases.All(r => r.Input.Hash != null),"Torrent index");
        var archive = await catalog.Browse(Kind.Archive,"Big Buck Bunny");
        Expect(archive.Length > 0,"Internet Archive search");
        var videos = await catalog.Releases(archive[0],null,default);
        Expect(videos.Any(r => r.Input.PublicVideo),"Internet Archive direct media");
        var url = new Uri("https://media.w3.org/2010/05/bunny/trailer.mp4");
        await FullAndResume(new Downloader(network),url,new Transfer { PublicSource=url, Folder=folder, Filename="trailer.mp4", Size=11053871 },
            "b2ded9ae5a20fa36ca8cec49ef923bffb5e1a51d9e8c1f8336273d2fa9d35ff0");
        var box = new TorBox(network);
        var grant = await box.Start(default);
        Expect(grant.Code.Length == 6 && grant.VerificationUrl.Host == "torbox.app","TorBox sign-in code and URL");
        await Task.Delay(TimeSpan.FromSeconds(grant.Interval));
        Expect((await box.Redeem(grant,default)) == null,"Unapproved sign-in stays pending");
    }
}
