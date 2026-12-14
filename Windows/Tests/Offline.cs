using Spool;
using System.Net;
using System.Text.Json;
using System.Collections.Concurrent;

internal static class Offline
{
    private static int count;
    private const string Token=MockTorBox.Token;
    private static void Check(bool ok,string description)
    {
        if (!ok) throw new UserError(description);
        count++;
    }
    private static async Task Throws(Func<Task> action,string description)
    {
        try { await action(); }
        catch (UserError ex)
        {
            Check(!ex.Message.Contains(Token),description + " leaked an API token");
            return;
        }
        throw new UserError(description + " did not fail");
    }
    private static async Task Until(Func<bool> predicate,string description)
    {
        for (int i=0; i<600 && !predicate(); i++) await Task.Delay(10);
        Check(predicate(),description);
    }
    private sealed class Memory : Spool.ICredentials
    {
        public string? Value;
        public void Forget() => Value=null;
        public string? Load() => Value;
        public void Save(string key) => Value=key;
    }
    private sealed class Handler(Func<HttpRequestMessage,HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage message,CancellationToken ct)
            => Task.FromResult(respond(message));
    }
    // Simulate the desktop dispatcher so state transitions are deterministic across awaits.
    private sealed class Dispatcher : SynchronizationContext
    {
        private readonly BlockingCollection<(SendOrPostCallback Fn, object? State)> messages = [];
        public override void Post(SendOrPostCallback d,object? state) => messages.Add((d,state));
        public void Run(Func<Task> start)
        {
            var previous=Current;
            SetSynchronizationContext(this);
            try
            {
                Task task=start();
                while (!task.IsCompleted)
                    if (messages.TryTake(out var msg,100)) msg.Fn(msg.State);
                task.GetAwaiter().GetResult();
            }
            finally { SetSynchronizationContext(previous); }
        }
    }
    public static void Run(string folder) => new Dispatcher().Run(async () =>
    {
        await Input();
        Console.WriteLine("PASS  Media, filename, episode and URL policies");
        await Cloud(folder);
        Console.WriteLine("PASS  TorBox authentication, creates, cache, torrent and web file contracts");
        await TransferChecks(folder);
        Console.WriteLine("PASS  Redirects, signed tokens, link checks, sizes and resume");
        await Queue(Path.Combine(folder,"queue"));
        Console.WriteLine("PASS  Account isolation, automatic selection, pause, cancel, concurrency, restart and storage");
        Console.WriteLine($"PASS  {count} offline assertions");
    });
    private static async Task Input()
    {
        Check(Source.Parse(MockTorBox.Hash).Type == SourceType.Magnet,"Raw hash");
        Check(Source.Parse("magnet:?xt=urn%3Abtih%3A"+MockTorBox.Hash).Hash == MockTorBox.Hash,"Magnet hash");
        Check(Source.Parse("https://server.org/movie.torrent?a=b").Type == SourceType.Torrent,"Torrent URL");
        Check(Source.Parse("http://example.org/video.mp4").Type == SourceType.Web,"Web link");
        Check(Source.Parse("https://archive.org/file.mp4").PublicVideo,"Public link");
        Check(!Source.Parse("https://archive.org/file.mp4?token=x").PublicVideo,"Query cannot be saved");
        foreach (var bad in new[] { "magnet:?xt=bad","file:///C:/video.mp4","https://user@site.org/a","javascript:alert(1)","http://test.org/a.torrent", "magnet:?xt=urn:btih:"+MockTorBox.Hash+"\nBAD" })
            await Throws(() => Task.FromResult(Source.Parse(bad)),"Malformed input");
        foreach (var privateText in new[] { "magnet:?abc","http://x.org/?key=x","file:/a","/Users/test/Movie","C:\\Movie","\\\\server\\file",MockTorBox.Hash,"~/movie" })
            Check(!Source.IsSearch(privateText),"Blocked search");
        Check(Source.IsSearch("Dune: Part Two"),"Title with punctuation");
        Check(Media.Clean(@"C:\folder\CON.mkv") == "_CON.mkv","Reserved names");
        Check(Media.Clean("../../.a:b?.mp4") == "a_b_.mp4","Path and alternate stream");
        Check(Media.Clean("x\u202egpj.mkv") == "x_gpj.mkv","Bidi controls");
        Check(Media.Clean(new string('a',500)+".mp4").EndsWith(".mp4"),"Extension survives truncation");
        Check(Episode.Parse("Extras/S01E02/TV_2x03_720p.mp4")?.Code == "S02E03","Leaf-first episode");
        Check(Episode.Parse("1920x1080.mkv") == null,"Resolution is not an episode");
        Check(Format.Time(3723) == "1:02:03" && Format.Time(125) == "2:05","Duration");
        foreach (var domain in new[] { "torbox.app","tb-cdn.cx","tb-cdn.io","tb-cdn.pw","tb-cdn.sh","tb-cdn.st","tb-cdn.to","tb-cdn.earth" })
            Check(Links.Signed("http://a."+domain+":80/"+Token+"?key=1%2B2").AbsoluteUri == "https://a."+domain+"/"+Token+"?key=1%2B2","Approved CDN upgrade");
        foreach (var url in new[] { "https://badtorbox.app/a","https://tb-cdn.io.evil.org/","https://root:pass@tb-cdn.sh/file",
            "https://api.torbox.app:444/file","https://torbox.app/file#token","https://-bad.torbox.app","https://x..tb-cdn.earth/",
            "https://127.0.0.1/a","https://other.invalid/a","ftp://torbox.app/a","https://torbox.app\\@evil.org", "https://torbox.app./file" })
            await Throws(() => Task.FromResult(Links.Signed(url)),"Untrusted signed location");
    }

    private static async Task Cloud(string folder)
    {
        var fixture = new MockTorBox();
        using var network=new Network(fixture);
        var api=new TorBox(network);
        var grant=await api.Start(default);
        Check(await api.Redeem(grant,default) == Token && grant.Code=="ABCDEF","Device sign-in");
        Check((await api.Verify(Token,default)).Id == 55,"Account");
        Check((await api.Add(Source.Parse(MockTorBox.Hash),Token,default)).Number == 42,"Magnet create");
        Check((await api.Add(Source.Parse("https://example.org/download?key=secret"),Token,default)).Number == 43,"Web create");
        var file=Path.Combine(folder,"test.torrent");
        File.WriteAllText(file,"d4:infod4:name5:videoee");
        await api.Add(Source.File(file),Token,default);
        await api.Add(Source.Parse("https://webtorrent.io/torrents/sintel.torrent"),Token,default);
        File.WriteAllText(file,"<html>403</html>");
        await Throws(() => api.Add(Source.File(file),Token,default),"Invalid torrent");
        Check(fixture.MagnetAdds==1 && fixture.WebAdds==1 && fixture.FileAdds==2,"Correct upload route");
        Check((await api.Cached([MockTorBox.Hash],Token,default)).Contains(MockTorBox.Hash),"Cache hit");
        var item=(await api.Page(CloudKind.Torrent,0,Token,default)).Single();
        Check(item.Ready && item.Files.Count(f => f.Savable) == 4,"Safe file list");
        Check(item.Match(new()) == null,"Pack requires selection");
        Check(item.Match(new(Episode:new(1,2)))?.Id == 2,"Select intended episode");
        Check(item.Match(new(Episode:new(4,5))) == null,"Never choose wrong episode");
        Check((item with { Restricted=true }).Match(new(Episode:new(1,2))) == null,"Restricted item");
        var web=(await api.Page(CloudKind.Web,0,Token,default)).Single();
        Check(web.Match(new())?.Id == 0,"File id zero");
        Check(Links.TorBox(await api.Link(new(55,web.Id,0),Token,default)),"Web direct link");
        Check(fixture.Errors.IsEmpty,"API validation");
        fixture.Limit=3;
        await Throws(() => api.Verify(Token,default),"Rate limited");
        var calls=fixture.ApiCalls;
        await Throws(() => api.Verify(Token,default),"Rate limit backoff");
        Check(fixture.ApiCalls==calls,"No requests during backoff");
        int redirects=0;
        using var blocked=new Network(new Handler(_ => { redirects++; return MockTorBox.Redirect("https://torbox.app/a"); }));
        await Throws(() => new TorBox(blocked).Verify(Token,default),"API redirect");
        Check(redirects==1,"Authorization never redirected");
    }

    private static async Task TransferChecks(string folder)
    {
        var fixture=new MockTorBox();
        using var network=new Network(fixture);
        var downloader=new Downloader(network);
        var api=new TorBox(network);
        var origin=new RemoteFile(55,new(CloudKind.Torrent,42),2);
        var link=await api.Link(origin,Token,default);
        var t=new Transfer { Folder=folder,Filename="Movie.mp4",Origin=origin,Size=fixture.Video.Length };
        File.WriteAllBytes(t.Partial,fixture.Video[..3040]);
        await downloader.Check(link,t.Size,default);
        Check(fixture.Checks==1 && new FileInfo(t.Partial).Length == 3040,"One-byte check preserves partial");
        var original=Path.Combine(folder,t.Filename);
        File.WriteAllText(original,"existing");
        var saved=await downloader.Save(link,t,null,default);
        Check(File.ReadAllText(original) == "existing" && saved != original,"Never overwrite a prior video");
        Check(File.ReadAllBytes(saved).SequenceEqual(fixture.Video) && fixture.ResumeOffset==3040,"Byte-range resume");
        await Throws(() => downloader.Check(link,t.Size+1,default),"Link size mismatch");
        Check(fixture.Errors.IsEmpty,"No token or cookie forwarding");
        foreach (var next in new[] { "https://untrusted.example/file","http://tb-cdn.io/a","https://fake-tb-cdn.io/" })
        {
            int count=0;
            using var invalid=new Network(new Handler(_ => { count++; return MockTorBox.Redirect(next); }));
            await Throws(() => new Downloader(invalid).Check(link,t.Size,default),"Bad redirect");
            Check(count==1,"Bad redirect stopped at origin");
        }
        using var html=new Network(new Handler(_ => new(HttpStatusCode.OK) { Content=new StringContent("<html/>",System.Text.Encoding.UTF8,"text/html") }));
        await Throws(() => new Downloader(html).Save(link,t,null,default),"HTML payload");
        using var badRange=new Network(new Handler(_ =>
        {
            var content=new ByteArrayContent([1,2,3]); content.Headers.ContentRange=new(1,3,4);
            return new(HttpStatusCode.PartialContent) { Content=content };
        }));
        await Throws(() => new Downloader(badRange).Check(link,4,default),"Wrong check range");
        await Throws(() => new Downloader(badRange).Save(link,t,null,default),"Wrong resume range");
        using var restart=new Network(new Handler(_ => new(HttpStatusCode.OK) { Content=new ByteArrayContent(fixture.Video) }));
        File.WriteAllText(t.Partial,"old data");
        Check(File.ReadAllBytes(await new Downloader(restart).Save(link,t,null,default)).SequenceEqual(fixture.Video),"Server ignored range");
    }

    private static async Task Queue(string folder)
    {
        var store=new LibraryStore(folder);
        store.Save(new Library { Folder=folder });
        var credentials=new Memory();
        var fixture=new MockTorBox { FailFirst=true, DelayMs=15 };
        using var network=new Network(fixture);
        var session=new Session(network,store,credentials);
        var film=Film.Spotlight[1];
        var release=new Release(Source.Parse(MockTorBox.Hash),"Open film collection","Test");
        await session.Connect(Token,default);
        await Until(() => !session.Refreshing,"First refresh");
        fixture.EmptyList=true;
        await session.Add(release,new(film,new(1,2)),true);
        await Until(() => session.Jobs.Any(t => t.Phase==Phase.Failed),"Failed transfer recorded");
        var job=session.Jobs.Single();
        Check(job.Origin?.File==2 && job.Error != null && !job.Error.Contains(Token),"Only requested episode queued");
        await session.CheckLink(job,default);
        Check(job.Phase == Phase.Paused && job.Error == null && fixture.Checks == 1,"Check link clears stale error");
        session.Resume(job);
        await Until(() => session.Library.Movies.Count == 1,"Resumed job imported");
        Check(fixture.LinksIssued == 3 && session.Library.Movies.Single().Name.Contains("S01E02"),"Fresh link on every attempt");
        fixture.EmptyList=false;
        await session.Refresh();
        var item=session.Items.First(i => i.Id.Kind == CloudKind.Torrent);
        fixture.SlowFiles=true;
        session.SaveFiles(item,item.Files);
        Check(session.Jobs.Count()==3 && session.Jobs.Count(t => t.Phase==Phase.Saving)==2,"Two slots and no duplicate or unsafe file");
        await Until(() => fixture.MaxParallel == 2,"Two file transfers in progress");
        var paused=session.Jobs.First();
        session.Pause(paused);
        Check(paused.Phase==Phase.Paused,"Pause");
        var cancel=session.Jobs.Last();
        File.WriteAllText(cancel.Partial,"partial");
        session.Cancel(cancel);
        await Until(() => !File.Exists(cancel.Partial) && session.Jobs.Count()==1,"Cancel removes partial only");
        Check(File.Exists(Path.Combine(folder,"Spool S01E02.en.srt")),"Saved selected subtitles");
        Check(fixture.MaxParallel == 2,"Concurrency limit");
        session.Disconnect();
        Check(session.Account==null && credentials.Value==null && !session.Jobs.Any(),"Disconnect hides jobs");
        await session.Connect(MockTorBox.Other,default);
        await Until(() => !session.Refreshing,"Switched account");
        Check(!session.Jobs.Any() && !session.Items.Any(),"Other account cannot access queue");
        await session.Connect(Token,default);
        await Until(() => !session.Refreshing,"Restored account");
        Check(session.Jobs.Single().Phase==Phase.Paused,"Manual pause restored");
        session.Library.Movies[0].Position=11; session.Library.Movies[0].Duration=91;
        session.Bookmark(film);
        session.Resume(paused);
        await session.Shutdown();
        var raw=File.ReadAllText(store.FilePath);
        Check(!raw.Contains(Token) && !raw.Contains("tb-cdn") && !raw.Contains("sig="),"No secret in persisted state");
        var restored=new Session(network,store,credentials);
        Check(restored.Library.Transfers.Single().Phase==Phase.Queued && restored.Library.Movies.Single().Resume &&
            restored.Library.Watchlist.Single().Id==film.Id,"Restart restores queue, watchlist and playback");
        fixture.SlowFiles=false;
        await restored.Start();
        await Until(() => restored.Library.Movies.Count==2 && !restored.Refreshing,"Queued transfer resumes after restart");
        fixture.FailAccount=true;
        await restored.Refresh();
        Check(restored.Account==null && restored.AccountIssue!=null && !restored.AccountIssue.Contains(Token),"Expired login redacted");
        Check(fixture.Errors.IsEmpty,"Authenticated request boundaries");
        await restored.Shutdown();
        var bad=new Library { Folder=folder };
        bad.Transfers.Add(new Transfer { Folder=folder,Filename="video.mp4",PublicSource=new Uri("https://archive.org/download/video.mp4?token="+Token) });
        await Throws(() => { store.Save(bad); return Task.CompletedTask; },"Do not persist private locations");
        File.WriteAllText(store.FilePath,"{ invalid");
        Check(store.Load().Movies.Count==0 && Directory.GetFiles(folder,"Unreadable-*.json").Length==1,"Preserve damaged JSON");
    }
}
