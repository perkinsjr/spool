using System.Diagnostics;

namespace Spool;

internal sealed partial class MainWindow
{
    private int mediaTab;
    private string libraryQuery = "";

    private bool MatchesTab(Movie m) => mediaTab == 0 || (mediaTab == 1 ? m.Resume : m.Finished);

    private Control LibraryView()
    {
        var entries = LocalLibrary.Group(State.Movies);
        if (route.LocalShow != null && entries.FirstOrDefault(e => e.Id == route.LocalShow && e.IsShow) is {} show)
            return LocalShowView(show);
        var header = Heading("On This PC",Row(9,Btn("Open folder",() => ShowFolder(State.Folder),"folder"),
            Btn("Open video",() => _ = PickFiles(),"plus","primary")));
        if (entries.Length == 0) return Stack(24,header,Empty("play","Your offline library",
            "Save a video from Downloads or drop a local file here to watch it. Spool remembers where you left off.",
            Btn("Choose videos",() => _ = PickFiles(),"folder")));
        var filter=new TextBox { Text=libraryQuery,Watermark="Find a video",MaxLength=240,Width=192,
            InnerLeftContent=IconOf("search",15,Dim).MarginOf(10,0,0,0) }.Named("Find a video");
        var tabs=Tabs(["All","In progress","Watched"],mediaTab,i => { mediaTab=i; Draw(); });
        var items = new Border();
        var stack = Stack(19,header,QueueBar(),Columns("*,Auto",10,tabs,filter),items);
        void Refresh()
        {
            var list = Stack(12);
            var query = libraryQuery.Trim();
            foreach (var entry in entries.OrderByDescending(e => e.Movies.Max(m => m.Played)))
            {
                if (!entry.Movies.Any(MatchesTab)) continue;
                if (!entry.Name.Contains(query,StringComparison.OrdinalIgnoreCase) &&
                    !entry.Movies.Any(m => m.Name.Contains(query,StringComparison.OrdinalIgnoreCase))) continue;
                list.Children.Add(entry.IsShow ? ShowRow(entry) : MovieRow(entry.Movies[0]));
            }
            if (list.Children.Count == 0) list.Children.Add(Empty("search","No videos here","Try a different filter or open another video."));
            items.Child=list;
        }
        filter.TextChanged += (_,_) => { libraryQuery=filter.Text ?? ""; Refresh(); };
        Refresh();
        return stack;
    }

    private Control ShowRow(LocalEntry entry)
    {
        var seasons=entry.Seasons;
        var total=seasons.Sum(s => s.Count);
        var watched=seasons.Sum(s => s.Watched);
        var resume=seasons.SelectMany(s => s.Episodes).Where(e => e.Movie.Resume && MatchesTab(e.Movie))
            .MaxBy(e => e.Movie.Played);
        var preferred=resume?.Episode.Season ?? seasons.First(s => s.Episodes.Any(e => MatchesTab(e.Movie))).Number;
        void Browse()
        {
            history.Push(route with { Offset=scroll.Offset.Y });
            Navigate(new(Page.Library,LocalShow:entry.Id,SeasonNumber:preferred));
        }
        var poster=entry.Film == null ? Box(IconOf("tv",24,Dim).Centered(),Raised,0,8) : art.Picture(entry.Film.Poster,8);
        poster.Width=62; poster.Height=86;
        var details=Format.Join(seasons.Length == 1 ? seasons[0].Name : $"{seasons.Length} seasons",
            total == 1 ? "1 episode" : $"{total} episodes",watched == 0 ? null : $"{watched} watched");
        var info=Stack(8,Txt(entry.Name,16,Ink,SemiBold).Hint(entry.Name),Txt(details,13,Dim));
        if (resume != null) info.Children.Add(Txt($"In progress  ·  {resume.Episode.Code}",12,Accent));
        if (watched > 0) info.Children.Add(Bar((double)watched/total));
        var data=Columns("Auto,*,Auto",15,poster,info.Align(HorizontalAlignment.Stretch),Row(8,Txt("Browse seasons",13,Soft,SemiBold),IconOf("next",17,Dim)));
        return Click(Box(data,Tile,14,12,Rim),"Browse " + entry.Name,Browse).Align(HorizontalAlignment.Stretch);
    }

    private Control LocalShowView(LocalEntry show)
    {
        var seasons=show.Seasons;
        int index=Math.Max(0,Array.FindIndex(seasons,s => s.Number == route.SeasonNumber));
        var season=seasons[index];
        var picker=Options(seasons.Select(s => s.Name),index,i =>
        {
            if (i == index) return;
            route=route with {SeasonNumber=seasons[i].Number};
            Draw();
        },"Season");
        var play=Btn(season.Number == 0 ? "Play specials" : "Play " + season.Name,
            () => PlayQueue(season.Playlist(),restart:true),"play","primary").Hint("Replace the queue and play from the first saved episode");
        var queued=season.Episodes.Where(e => State.PlayQueue.Contains(e.Movie.Id)).DistinctBy(e => e.Episode.Number).Count() == season.Count;
        var add=Btn(queued ? "Queued" : "Queue season",() =>
        {
            State.QueueSeason(season);
            session.Save();
            Toast(season.Name + " added to queue");
        },queued ? "check" : "plus");
        add.IsEnabled=!queued;
        var controls=Columns("Auto,*,Auto",12,picker,Txt($"{season.Watched} of {season.Count} watched",13,Dim),Row(9,add,play));
        var list=Stack(12);
        foreach (var item in season.Episodes)
            list.Children.Add(MovieRow(item.Movie,item.Label,() => PlayQueue(season.Playlist(item))));
        return Stack(18,Heading(show.Name,Btn("On This PC",Back,"left","ghost")),QueueBar(),controls,list);
    }

    private Control QueueBar()
    {
        var queue=State.QueuedMovies();
        if (queue.Length == 0) return new Border { IsVisible=false };
        void ShowQueue()
        {
            var rows=Stack(7);
            foreach (var item in queue)
            {
                var button=Btn(item.PlaybackTitle,() =>
                {
                    Dismiss();
                    PlayQueue(queue.SkipWhile(m => m != item));
                },"play");
                button.HorizontalAlignment=HorizontalAlignment.Stretch;
                button.HorizontalContentAlignment=HorizontalAlignment.Left;
                rows.Children.Add(button);
            }
            Modal("Queue",rows);
        }
        var open=Btn($"Queue ({queue.Length})",ShowQueue,style:"ghost",tint:Accent);
        var play=Btn(queue[0].Resume ? "Resume queue" : "Play queue",() => PlayQueue(queue),"play");
        var clear=Tool("close","Clear queue",() => { State.PlayQueue.Clear(); session.Save(); });
        return Box(Columns("Auto,*,Auto",12,open,Txt(queue[0].PlaybackTitle,14,Soft),Row(8,play,clear)),Tile,9,11,Rim);
    }

    private Control MovieRow(Movie movie, string? label = null, Action? playFromHere = null)
    {
        bool present = File.Exists(movie.Path);
        var artView=art.Picture(movie.Selection.Film?.Poster,8);
        artView.Width=62; artView.Height=86;
        string status=movie.Finished ? "Watched" : movie.Resume ? Format.Time(movie.Duration-movie.Position) + " left" : "";
        var meta=Format.Join(Media.Extension(movie.Path).ToUpperInvariant(),Format.Bytes(movie.Bytes),status);
        var info=Stack(7,Txt(label ?? movie.Name,16,Ink,SemiBold).Hint(movie.Name),Txt(meta,12.5,Dim),
            Txt(present ? movie.Path : "File missing · " + movie.Path,12,present ? Dim : Bad).Hint(movie.Path));
        if (movie.Resume) info.Children.Add(Bar(movie.Progress));
        var play=Btn(movie.Resume ? "Resume" : "Play",() => Play(movie),"play","primary");
        play.IsEnabled=present;
        var menu=Tool("dots","Video options",() => VideoOptions(movie,playFromHere));
        var data=Columns("Auto,*,Auto",15,artView,info.Align(HorizontalAlignment.Stretch),Row(9,play,menu));
        return Box(data,Tile,14,12,Rim);
    }

    private void VideoOptions(Movie movie, Action? playFromHere)
    {
        var file=Btn("Show in Explorer",() => { Dismiss(); ShowFolder(movie.Path,true); },"folder");
        var restart=Btn("Play from beginning",() => { Dismiss(); Play(movie,true); },"play");
        var watched=Btn(movie.Finished ? "Mark as unwatched" : "Mark as watched",() =>
        {
            movie.Finished=!movie.Finished;
            movie.Position=0;
            session.Save(); Dismiss();
        },"check");
        var remove=Btn("Remove from library",() => Ask("Remove from library?",
            "The video will remain on disk. You can open it again at any time.","Remove",() => { State.Remove(movie); session.Save(); }),"close","ghost",Bad);
        var add=Btn("Add to queue",() =>
        {
            Dismiss();
            if (State.AddToQueue(movie)) { session.Save(); Toast("Added to queue"); }
            else Toast("Already in the queue");
        },"plus");
        var actions=Stack(13,Copy(movie.PlaybackTitle),restart);
        if (playFromHere != null) actions.Children.Add(Btn("Play from here",() => { Dismiss(); playFromHere(); },"play"));
        actions.Children.AddRange([add,file,watched,remove]);
        Modal("Video options",actions,430);
    }
    private Control SettingsView()
    {
        var account=session.Account;
        var action = account == null ? Btn("Connect account",() => SignIn(),"box","primary") :
            Btn("Disconnect",() => Ask("Disconnect TorBox?","Spool will remove the saved login and pause TorBox transfers on this PC. Your videos stay in place.",
            "Disconnect",session.Disconnect));
        action.IsEnabled=!session.Connecting;
        var details=Stack(6,Txt("TorBox",16,Ink,SemiBold),Txt(account?.Email is { Length: > 0 } email ? email :
            account != null ? "Connected" : session.Connecting ? "Connecting…" : "Disconnected",13,account == null ? Dim : Good));
        var access=Stack(15,Columns("Auto,*,Auto",13,Box(IconOf("box",22,Accent),Brush("#35221D"),12,12).Centered(),details,action));
        if (session.AccountIssue != null) access.Children.Add(Copy(session.AccountIssue,Bad));
        if (account == null && session.Remembered && !session.Connecting)
            access.Children.Add(Btn("Remove saved login",() => Ask("Remove saved login?",
                "Remove the saved TorBox key from this PC. Your downloads stay in place.","Remove login",session.Disconnect)).StartAt());
        var security = Stack(11,Txt("Security",16,Ink,SemiBold));
        if (account != null)
        {
            var keep = new CheckBox { Content="Remember me on this PC", IsChecked=session.Remembered, Foreground=Soft }
                .Named("Remember me on this PC");
            keep.Click += (_,_) =>
            {
                try { session.SetRemembered(keep.IsChecked == true); }
                catch (Exception ex) { keep.IsChecked=session.Remembered; Toast(UserError.Explain(ex)); }
            };
            security.Children.Add(Stack(2,keep,Copy(session.Remembered ?
                "Windows encrypts your key for this Windows account. Turn this off to remove it now." :
                "Session only. Spool forgets your key when you quit.",Dim)));
        }
        var appLock = session.Lock;
        var requireHello = new CheckBox { Content="Lock Spool on launch", IsChecked=appLock.Enabled,
            Foreground=Soft, IsEnabled=helloAvailable && !appLock.Verifying }.Named("Lock Spool on launch");
        requireHello.Click += async (_,_) =>
        {
            bool requested = requireHello.IsChecked == true;
            requireHello.IsChecked = appLock.Enabled;
            requireHello.IsEnabled = false;
            try { await appLock.SetEnabled(requested,Lifetime); }
            catch (Exception ex) { if (!closing) Toast(UserError.Explain(ex)); }
            finally { Redraw(); }
        };
        security.Children.Add(Stack(2,requireHello,Copy(helloAvailable ?
            "Use Windows Hello before opening your library or restoring TorBox." :
            "The Windows Hello app lock requires Windows 11.",Dim)));
        var folder = Stack(9,Txt("Download folder",16,Ink,SemiBold),Txt(State.Folder,13,Soft,Normal,true,3).Hint(State.Folder),
            Txt("Changes apply to new transfers.",12,Dim));
        var change = Btn("Change folder",() => _ = ChooseFolder(),"folder");
        var automatic = new CheckBox { Content="Save videos to this PC when they’re ready on TorBox", IsChecked=State.Automatic, Foreground=Soft };
        automatic.IsCheckedChanged += (_,_) => { State.Automatic=automatic.IsChecked == true; session.Save(false); };
        const string cleanupLabel = "Delete from TorBox after download";
        var cleanup = new CheckBox { Content=cleanupLabel, IsChecked=session.AutoDeleteFromTorBox,
            IsEnabled=account != null, Foreground=Soft }.Named(cleanupLabel);
        cleanup.Click += (_,_) =>
        {
            session.AutoDeleteFromTorBox = cleanup.IsChecked == true;
            cleanup.IsChecked = session.AutoDeleteFromTorBox;
        };
        var cleanupInfo = Copy(account == null ? "Connect TorBox to set this for your account." :
            "Once every main video is saved on this PC, Spool permanently deletes the entire TorBox item, including extras and subtitles.",Dim);
        var storage=Stack(15,Columns("*,Auto",18,folder,change),automatic,Stack(2,cleanup,cleanupInfo),
            Btn("Open download folder",() => ShowFolder(State.Folder),"open","ghost",Accent).StartAt());
        void Notices()
        {
            try
            {
                var path=Path.Combine(AppContext.BaseDirectory,"Notices","Acknowledgements.txt");
                if (!File.Exists(path)) throw new UserError("The acknowledgements file is missing. Reinstall Spool.");
                Process.Start(new ProcessStartInfo("notepad.exe","\"" + path + "\"") { UseShellExecute=false });
            }
            catch (Exception e) { Toast(UserError.Explain(e)); }
        }
        var software=new CheckBox { Content="Use software decoding and video output", IsChecked=State.SoftwareVideo || Program.CompatibilityRuntime,
            IsEnabled=!Program.CompatibilityRuntime,Foreground=Soft };
        software.IsCheckedChanged += (_,_) => { State.SoftwareVideo=software.IsChecked == true; session.Save(false); };
        var video=Stack(8,Txt("Playback",16,Ink,SemiBold),software,Copy("Try this if a video has sound but no picture. The change applies the next time you open a video.",Dim));
        var about=Stack(11,Txt("Spool for Windows  ·  1.4.0",16,Ink,SemiBold),
            Copy("Search uses Cinemeta and Internet Archive. Opening a title queries Torrentio. When connected, Spool checks torrent hashes with TorBox. Only download media you have permission to use.",Dim),
            Row(10,Btn("Keyboard shortcuts",Shortcuts,"pc"),Btn("Acknowledgements",Notices,"file","ghost",Soft)));
        return Stack(18,Heading("Settings"),Box(access,Tile,21,13,Rim),Box(security,Tile,21,13,Rim),Box(storage,Tile,21,13,Rim),Box(video,Tile,21,13,Rim),Box(about,Tile,21,13,Rim));
    }
    private async Task ChooseFolder()
    {
        try
        {
            var selected=await StorageProvider.OpenFolderPickerAsync(new() { Title="Choose a download folder", AllowMultiple=false });
            if (selected.FirstOrDefault()?.TryGetLocalPath() is not {} folder) return;
            using (File.Create(Path.Combine(folder,$".spool-check-{Guid.NewGuid():N}"),1,FileOptions.DeleteOnClose)) { }
            State.Folder=folder;
            session.Save();
            Toast("New transfers will use this folder.");
        }
        catch (Exception ex) { Toast(UserError.Explain(ex)); }
    }
    private void Shortcuts()
    {
        var table=Stack(14);
        foreach (var (key,action) in new[]
        {
            ("Ctrl+K  /  Ctrl+F","Search"),("Ctrl+L","Add link"),("Ctrl+O","Open videos or a torrent"),
            ("Ctrl+1 through Ctrl+6","Switch sections"),("Ctrl+,","Settings"),("Alt+Left","Back"),
            ("Space","Play or pause"),("Left  /  Right","Seek 10 seconds"),("Up  /  Down","Adjust volume"),
            ("M","Mute or unmute"),("F  /  double-click","Toggle full screen"),("Esc","Exit full screen or close")
        }) table.Children.Add(Columns("170,*",14,Chip(key).StartAt(),Txt(action,14,Soft)));
        Modal("Keyboard shortcuts",table,495);
    }
}
