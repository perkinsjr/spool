using System.Reflection;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using Avalonia.VisualTree;
using LibVLCSharp.Shared;
using Spool;

internal static class Smoke
{
    private static string root = "";
    private static string samples = "";
    private static string mode = "";
    private static int exit = 1;
    private static bool foreground;
    private static readonly MockTorBox fixture = new() { FailFirst=true,AllowPublic=true,DelayMs=40,SlowFiles=true };
    private static MainWindow window = null!;
    private static readonly string temp=Path.Combine(Path.GetTempPath(),"SpoolSmoke-" + Guid.NewGuid().ToString("N"));

    [STAThread]
    public static int Main(string[] args)
    {
        if (args.Length < 2) { Console.WriteLine("Usage: Spool.Smoke outputFolder samplesFolder [ui|play|cloud|series|security|cleanup|all]"); return 2; }
        root = Path.GetFullPath(args[0]); samples=Path.GetFullPath(args[1]);
        mode = args.Length > 2 ? args[2] : "all";
        foreground=args.Contains("--foreground");
        Directory.CreateDirectory(root);
        Directory.CreateDirectory(temp);
        var store=new LibraryStore(temp);
        store.Save(new Library { Volume=0,Folder=temp });
        Func<string,Task<bool>>? verify = null;
        if (mode == "cleanup") fixture.AllowPublic=fixture.FailFirst=false;
        if (mode == "security")
        {
            fixture.AllowPublic=false;
            File.WriteAllText(Path.Combine(temp,"AppLock"),"1");
            var confirmations = new Queue<bool>([false,true,false,true,true]);
            verify = _ => Task.FromResult(confirmations.Dequeue());
        }
        App.WindowFactory = () =>
        {
            var network=new Network(mode is "cloud" or "security" or "cleanup" ? fixture : null);
            window = new MainWindow(network,temp,[],silent:true,verify:verify) { ShowActivated=false, ShowInTaskbar=false };
            if (!foreground)
            {
                window.WindowStartupLocation=WindowStartupLocation.Manual;
                window.Position=new PixelPoint(-10000,-10000);
            }
            window.Opened += (_,_) => Dispatcher.UIThread.Post(Run);
            return window;
        };
        try
        {
            var builder=Spool.Program.Build();
            if (args.Contains("--software")) builder.With(new Win32PlatformOptions { RenderingMode=[Win32RenderingMode.Software] });
            builder.StartWithClassicDesktopLifetime([]);
        }
        catch (Exception e) { Console.Error.WriteLine(e); exit=1; }
        finally { try { Directory.Delete(temp,true); } catch { } }
        return exit;
    }

    private static T? Field<T>(object instance,string name) => (T?)instance.GetType().GetField(name,BindingFlags.NonPublic|BindingFlags.Instance)?.GetValue(instance);
    private static MediaPlayer? Player => Field<object>(window,"playback") is {} p ? Field<MediaPlayer>(p,"player") : null;
    private static IEnumerable<T> Controls<T>() where T:Control => window.GetVisualDescendants().OfType<T>().Where(c => c.IsEffectivelyVisible && !c.GetVisualAncestors().OfType<Control>().Any(a => !a.IsHitTestVisible));
    private static T? Find<T>(string label) where T:Control => Controls<T>().FirstOrDefault(c => AutomationProperties.GetName(c) == label);
    private static bool Has(string value) => Controls<TextBlock>().Any(t => t.Text?.Contains(value,StringComparison.OrdinalIgnoreCase) == true);
    private static async Task Wait(Func<bool> found,string name,int seconds=22)
    {
        var until=DateTime.UtcNow.AddSeconds(seconds);
        while (!found() && DateTime.UtcNow < until) await Task.Delay(120);
        if (!found()) throw new Exception("Timed out waiting for " + name);
        Console.WriteLine("PASS  " + name);
    }
    private static async Task Click(string label)
    {
        await Wait(() => Find<Button>(label) is { IsEnabled:true },"button " + label,10);
        Find<Button>(label)!.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        await Task.Delay(180);
    }
    private static async Task Capture(string name)
    {
        await Task.Delay(250);
        var content=(Control)window.Content!;
        var size=PixelSize.FromSize(content.Bounds.Size,1);
        using var target=new RenderTargetBitmap(size,new Vector(96,96));
        target.Render(content);
        target.Save(Path.Combine(root,name+".png"));
        Console.WriteLine("Saved " + name + "   " + size);
    }
    private static async void Run()
    {
        try
        {
            if (mode is "all" or "ui")
            {
                await Wait(() => Controls<Image>().Count(i => i.Source != null) >= 8,"Discover artwork",38);
                await Task.Delay(950);
                await Capture("discover");
                await Click("Add to Watchlist");
                await Click("Watchlist");
                await Wait(() => Has("Dune: Part Two"),"saved title");
                await Click("Movies");
                await Task.Delay(350);
                await Capture("movies");
                await Click("TV Shows");
                await Wait(() => Controls<Image>().Any(i => i.Source != null),"TV show covers");
                var search=Find<TextBox>("Search movies and TV shows")!;
                search.Text="Big Buck Bunny";
                await Wait(() => Find<Button>("Big Buck Bunny") != null,"movie search");
                await Task.Delay(1600);
                await Capture("search");
                await Click("Big Buck Bunny");
                await Wait(() => Has("W3C"),"direct source");
                await Task.Delay(700);
                await Capture("detail");
                await Click("Download");
                await Wait(() => Find<Button>("Save directly to PC") != null,"review dialog");
                await Capture("review");
                await Click("Close");
                await Click("Add link");
                await Capture("add-link");
                await Click("Close");
                await Click("Downloads");
                await Click("Connect account");
                await Capture("signin");
                await Click("Close");
                await Click("Settings");
                await Capture("settings");
                window.Width=915; window.Height=620;
                await Click("Discover");
                await Task.Delay(1100);
                await Capture("compact");
                await Click("On This PC");
                await Capture("empty");
            }
            if (mode == "cloud") await Cloud();
            if (mode == "cleanup") await Cleanup();
            if (mode == "security") await Security();
            if (mode == "series") await SeriesAndDirect();
            if (mode is "all" or "play")
            {
                window.Width=1140; window.Height=740;
                await Playback("trailer.mp4",false);
                await Playback("test5.mkv",true);
                await SeasonPlayback();
                await Capture("library");
            }
            Console.WriteLine("PASS  All selected window checks");
            exit=0;
        }
        catch (Exception e)
        {
            Console.Error.WriteLine(e);
            Console.Error.WriteLine("Visible labels: " + string.Join(" | ",Controls<TextBlock>().Take(42).Select(t => t.Text)));
            try { await Capture("problem"); } catch { }
        }
        finally { window.Close(); }
    }
    private static async Task SeriesAndDirect()
    {
        var session=Field<Session>(window,"session")!;
        await Click("Next feature");
        await Wait(() => Has("Severance"),"featured TV series");
        await Click("Find downloads");
        await Wait(() => Find<ComboBox>("Season")?.ItemCount >= 2,"season picker");
        Find<ComboBox>("Season")!.SelectedIndex=1;
        await Wait(() => (Find<ComboBox>("Episode")?.SelectedItem as Episode)?.Season == 2,"switch seasons");
        Find<ComboBox>("Episode")!.SelectedIndex=1;
        await Wait(() => (Find<ComboBox>("Episode")?.SelectedItem as Episode)?.Code == "S02E02","select episode");
        await Wait(() => Find<Button>("Download") != null,"episode releases",36);
        await Capture("episode");
        await Click("Download");
        await Wait(() => Has("S02E02"),"review includes selected episode");
        await Click("Close");
        await Click("Enter manually");
        await Wait(() => Find<NumericUpDown>("Season")?.Value == 2 && Find<NumericUpDown>("Episode")?.Value == 2,"manual episode selection");
        await Click("Add link");
        Find<TextBox>("Download address")!.Text="https://media.w3.org/2010/05/bunny/trailer.mp4";
        await Click("Continue");
        await Click("Save directly to PC");
        await Wait(() => session.Library.Movies.Count == 1 && !session.Jobs.Any(),"direct public download",90);
        var file=session.Library.Movies.Single().Path;
        string hash=Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(File.ReadAllBytes(file)));
        if (hash != "b2ded9ae5a20fa36ca8cec49ef923bffb5e1a51d9e8c1f8336273d2fa9d35ff0") throw new Exception("Unexpected trailer bytes");
        await Click("On This PC");
        await Wait(() => Has("trailer"),"video listed without autoplay");
        await Click("Video options");
        await Click("Remove from library");
        await Click("Remove");
        await Wait(() => session.Library.Movies.Count == 0 && File.Exists(file),"removal leaves the video on disk");
    }

    private static async Task Security()
    {
        const string remember = "Remember me on this PC", requireHello = "Lock Spool on launch";
        var session = Field<Session>(window,"session")!;
        var bin = Path.Combine(temp,"TorBox.bin");
        async Task Toggle(string label, bool value)
        {
            await Wait(() => Find<CheckBox>(label) is { IsEnabled:true } check && check.IsChecked != value,label);
            var box = Find<CheckBox>(label)!;
            box.IsChecked = value;
            box.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await Task.Delay(180);
        }

        await Wait(() => Has("Spool is locked") && Find<Button>("Unlock Spool")?.IsEnabled == true,"cancelled unlock");
        if (Find<Button>("Settings") != null || fixture.ApiCalls != 0 || !session.Lock.Locked)
            throw new Exception("Workspace accessible before unlock");
        await Click("Unlock Spool");
        await Click("Settings");
        await Toggle(requireHello,false);
        await Wait(() => Find<CheckBox>(requireHello)?.IsChecked == true && session.Lock.Enabled,"failed disable stays locked");
        await Toggle(requireHello,false);
        await Wait(() => !session.Lock.Enabled,"verified disable");
        await Toggle(requireHello,true);
        await Wait(() => session.Lock.Enabled,"verified enable");
        await Click("Connect account");
        await Wait(() => Find<CheckBox>(remember)?.IsChecked == false,"session-only default");
        Find<CheckBox>(remember)!.IsChecked=true;
        await Click("Use an API key instead");
        await Wait(() => Find<CheckBox>(remember)?.IsChecked == true,"remember choice follows sign-in method");
        Find<CheckBox>(remember)!.IsChecked=false;
        var field = Find<TextBox>("TorBox API key")!;
        if (field.IsUndoEnabled || field.PasswordChar == default) throw new Exception("Unprotected login field");
        field.Text=MockTorBox.Token;
        await Click("Connect account");
        await Wait(() => session.Account != null && !session.Refreshing && field.Text == "" && !File.Exists(bin),
            "session-only login without a saved key");
        await Toggle(remember,true);
        await Wait(() => session.Remembered && File.Exists(bin),"remember from Settings");
        if (new WindowsCredentials(temp).Load() != MockTorBox.Token ||
            File.ReadAllBytes(bin).AsSpan().IndexOf(System.Text.Encoding.UTF8.GetBytes(MockTorBox.Token)) >= 0)
            throw new Exception("Windows credential protection failed");
        await Toggle(remember,false);
        await Wait(() => !session.Remembered && session.Account != null && !File.Exists(bin),"remove key while connected");
        if (File.ReadAllText(Path.Combine(temp,"Library.json")).Contains(MockTorBox.Token))
            throw new Exception("Credential in library");
    }

    private static async Task Cleanup()
    {
        var session = Field<Session>(window,"session")!;
        await session.Connect(MockTorBox.Token,default,remember:false);
        await Wait(() => session.Items.Count == 2,"two simulated TorBox items");
        await Click("Settings");
        var toggle = Find<CheckBox>("Delete from TorBox after download")!;
        if (toggle.IsChecked != false) throw new Exception("Unexpected automatic deletion");
        toggle.IsChecked=true;
        toggle.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        await Wait(() => session.AutoDeleteFromTorBox,"cleanup enabled in Settings");
        toggle.BringIntoView();
        await Capture("cleanup-settings");
        await Click("Downloads");
        await Click("TorBox");
        await Capture("cleanup-items");
        await Click("Choose files");
        await Wait(() => Has("Auto-delete is on"),"file picker explains whole-item cleanup");
        Find<CheckBox>("Spool S01E01.mp4")!.IsChecked=true;
        await Click("Save to PC");
        await Wait(() => session.Library.Movies.Count == 1 && !session.Jobs.Any() &&
            !session.Deleting(new(CloudKind.Torrent,42)),"partial season retained");
        await Click("TorBox");
        await Click("Save to PC");
        await Wait(() => session.Library.Movies.Count == 2 && session.Items.Count == 1 &&
            fixture.Deletes.Single().Kind == CloudKind.Web,"completed web item removed automatically");
        await Click("TorBox");
        await Click("Delete from TorBox");
        await Wait(() => Has("Open film collection") && Has("all its files"),"named confirmation");
        await Capture("cleanup-confirm");
        await Click("Keep");
        if (fixture.Deletes.Count != 1) throw new Exception("Cancelled deletion was sent");
        await Click("Delete from TorBox");
        await Click("Delete from TorBox");
        await Wait(() => session.Items.Count == 0 && fixture.Deletes.Count == 2,"manual delete");
        if (session.Library.Movies.Count != 2 || !session.Library.Movies.All(m => File.Exists(m.Path)))
            throw new Exception("Deletion affected local files");
    }

    private static async Task Cloud()
    {
        fixture.Video = File.ReadAllBytes(Path.Combine(samples,"trailer.mp4"));
        var session = Field<Session>(window,"session")!;
        await Click("Downloads");
        await Click("Connect account");
        await Click("Use an API key instead");
        Find<TextBox>("TorBox API key")!.Text=MockTorBox.Token;
        await Click("Connect account");
        await Wait(() => Has("Open film collection") && Has("Big Buck Bunny"),"both TorBox lists");
        await Capture("torbox");
        await Click("Choose files");
        await Wait(() => Find<CheckBox>("Spool S01E02.mp4") != null,"episode selector");
        if (Has("invalid.mkv") || Has("file.exe")) throw new Exception("Unsafe files were offered");
        Find<CheckBox>("Spool S01E02.mp4")!.IsChecked=true;
        await Capture("select");
        await Click("Save to PC");
        await Wait(() => Has("HTTP 403"),"failed transfer action");
        await Capture("failed");
        await Click("Check link");
        await Wait(() => Has("Paused") && !Has("HTTP 403") && fixture.Checks == 1,"fresh link successfully checked");
        await Click("Resume");
        await Wait(() => session.Library.Movies.Count == 1 && !session.Jobs.Any(),"file saved");
        await Click("On This PC");
        await Click("Browse Spool");
        await Wait(() => Has("Episode 2") && Has("Play Season 1"),"episode in local library");
        if (!File.ReadAllBytes(session.Library.Movies[0].Path).SequenceEqual(fixture.Video) || fixture.LinksIssued != 3)
            throw new Exception("Unexpected file or stale link");
        await Capture("library");
        await Click("Downloads");
        await Click("TorBox");
        await Click("Save to PC");
        await Wait(() => session.Library.Movies.Count == 2,"web download saved");
        await Click("Add link");
        Find<TextBox>("Download address")!.Text=MockTorBox.Hash;
        await Click("Continue");
        await Click("Add to TorBox");
        await Wait(() => fixture.MagnetAdds == 1 && !session.Refreshing,"magnet submitted");
        await Click("Settings");
        await Click("Disconnect");
        var confirm=Controls<Button>().Last(b => AutomationProperties.GetName(b)=="Disconnect");
        confirm.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        await Wait(() => session.Account == null && !File.Exists(Path.Combine(temp,"TorBox.bin")),"credentials removed");
        if (File.ReadAllText(Path.Combine(temp,"Library.json")).Contains(MockTorBox.Token)) throw new Exception("Persisted key");
    }

    private static async Task SeasonPlayback()
    {
        var library=Field<Session>(window,"session")!.Library;
        var paths=new[] { 10,1,2 }.Select(number => Path.Combine(temp,$"Test.Show.S18E{number:D2}.mp4")).ToArray();
        foreach (var path in paths) File.Copy(Path.Combine(samples,"trailer.mp4"),path);
        window.Receive(paths);
        await Click("Browse Test Show");
        await Click("Queue season");
        await Wait(() => Has("Queue (3)") && Player == null,"queue without autoplay");
        await Click("Play Season 18");
        await Wait(() => Player is { IsPlaying:true, Length:>2500 } && Has("S18E01"),"play season from episode 1");
        var first=Player!;
        first.Time=first.Length-1400;
        await Wait(() => Player is { IsPlaying:true } && Player != first && Has("S18E02"),"automatic advance to episode 2");
        await Wait(() => library.QueuedMovies().Length == 2 && library.Movies.Single(m => m.Path == paths[1]).Finished,"mark only the completed episode watched");
        await Click("Next video");
        await Wait(() => Player is { IsPlaying:true } && Has("S18E10"),"skip to episode 10");
        await Click("Back to library");
        await Wait(() => Has("Queue (1)") && !library.Movies.Single(m => m.Path == paths[2]).Finished,"keep the queue on close");
        await Click("Clear queue");
        await Wait(() => library.PlayQueue.Count == 0,"clear queue");
    }

    private static async Task Playback(string file,bool multi)
    {
        var path=Path.Combine(samples,file);
        if (!File.Exists(path)) throw new Exception("Missing sample " + file);
        window.Receive([path]);
        await Wait(() => Player is { IsPlaying:true, Time:>400, Length:>2500 },file + " playback",35);
        await Wait(() => Player!.VoutCount > 0,file + " video output");
        var player=Player!;
        Console.WriteLine($"Playing {file}, length {player.Length} ms, audio {player.AudioTrackCount}, subtitles {player.SpuCount}");
        await Task.Delay(700);
        using var medium=player.Media ?? throw new Exception("No playing medium");
        await Wait(() => medium.Statistics.DecodedVideo > 0 && medium.Statistics.DisplayedPictures > 0, "video frames decoded and displayed");
        if (medium.Statistics.PlayedAudioBuffers != 0) throw new Exception("Smoke tests require silent playback");
        Console.WriteLine($"Video decoded {medium.Statistics.DecodedVideo}, displayed {medium.Statistics.DisplayedPictures}, audio buffers played {medium.Statistics.PlayedAudioBuffers}");
        if (multi)
        {
            await Wait(() => medium.Tracks.Count(t => t.TrackType == TrackType.Audio) >= 2 && player.SpuDescription.Count(t => t.Id >= 0) >= 6,"audio and subtitle track metadata");
            var subtitle=player.SpuDescription.Last(t => t.Id >= 0);
            player.SetSpu(subtitle.Id);
            await Wait(() => player.Spu == subtitle.Id,"switch subtitles");
            var checkpoint = medium.Statistics.DisplayedPictures;
            await Wait(() => medium.Statistics.DisplayedPictures > checkpoint + 12 && player.IsPlaying,"video continues after track change");
        }
        await Click("Forward 10 seconds");
        await Wait(() => player.Time > 7000,"seek");
        await Click("Play or pause  (Space)");
        await Wait(() => player.State == VLCState.Paused,"pause");
        await Capture("player");
        if (foreground)
        {
            await Click("Toggle full screen  (F)");
            await Wait(() => window.WindowState == WindowState.FullScreen,"fullscreen");
            await Click("Toggle full screen  (F)");
        }
        await Click("Back to library");
        await Wait(() => Player == null && Find<Button>("Resume") != null,"resume point saved");
        await Click("Resume");
        await Wait(() => Player is { IsPlaying:true, Time:>6000 },"resume after closing player");
        await Click("Back to library");
        await Wait(() => Has("On This PC"),"return to library");
    }
}
