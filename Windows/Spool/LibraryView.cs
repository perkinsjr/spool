using System.Diagnostics;

namespace Spool;

internal sealed partial class MainWindow
{
    private int mediaTab;
    private string libraryQuery = "";

    private bool MatchesTab(Movie m) => mediaTab == 0 || (mediaTab == 1 ? m.Resume : m.Finished);

    private Control LibraryView(ref double offset)
    {
        var entries = LocalLibrary.Group(State.Movies);
        if (route.LocalShow != null && entries.FirstOrDefault(e => e.Id == route.LocalShow && e.IsShow) is {} show)
            return LocalShowView(show);
        if (route.LocalShow != null)
        {
            // Removing the last episode also closes this show's detail page.
            route = history.TryPeek(out var previous) && previous is { Page: Page.Library, LocalShow: null }
                ? history.Pop() : new(Page.Library);
            offset = route.Offset;
        }
        var header = Heading("On This PC",Row(9,Btn("Open folder",() => ShowFolder(State.Folder),"folder"),
            Btn("Open video",() => _ = PickFiles(),"plus","primary")));
        if (entries.Length == 0) return Stack(24,header,Empty("play","Your offline library",
            "Save a video from Downloads or drop a local file here to watch it. Spool remembers where you left off.",
            Btn("Choose videos",() => _ = PickFiles(),"folder")));
        var filter=FilterField("Find a video",libraryQuery);
        filter.HorizontalAlignment = HorizontalAlignment.Right;
        filter.Width = Math.Clamp(Usable-490,105,192);
        var tabs=Tabs(["All","In progress","Watched"],mediaTab,i => { mediaTab=i; Draw(); });
        var items = new Border();
        var sort = SortMenu(SortSection.Library);
        var tools = Usable >= 675 ? (Control)Columns("Auto,*,Auto",10,tabs,filter,sort)
            : Stack(10,tabs,Columns("*,Auto",10,filter.StartAt(),sort));
        if (Usable < 675) filter.Width = 192;
        var stack = Stack(19,header,QueueBar(),tools,items);
        var order = State.OrderFor(SortSection.Library);
        var ordered = order.Entries(entries).ToArray();
        void Refresh()
        {
            var list = Stack(24);
            var query = libraryQuery.Trim();
            var matches = ordered.Where(entry => entry.Movies.Any(MatchesTab) &&
                (entry.Name.Contains(query,StringComparison.OrdinalIgnoreCase) || entry.Movies.Any(m => m.Matches(query))));
            int columns = Math.Clamp((int)((Usable+18)/278),2,6);
            double height = (Usable-18*(columns-1))/columns*9/16;
            foreach (var group in matches.Chunk(columns))
            {
                var cards = group.Select(entry => LibraryTile(entry,order.Detail(entry.Film),height)).ToArray();
                list.Children.Add(Columns(string.Join(',',Enumerable.Repeat("*",columns)),18,cards));
            }
            if (list.Children.Count == 0) list.Children.Add(Empty("search","No videos here","Try a different filter or open another video."));
            items.Child=list;
        }
        filter.TextChanged += (_,_) => { libraryQuery=filter.Text ?? ""; Refresh(); };
        Refresh();
        return stack;
    }

    private Control LibraryTile(LocalEntry entry, string? detail,double height)
    {
        var seasons=entry.Seasons;
        var total=seasons.Sum(s => s.Count);
        var watched=seasons.Sum(s => s.Watched);
        var resume=seasons.SelectMany(s => s.Episodes).Where(e => e.Movie.Resume && MatchesTab(e.Movie))
            .MaxBy(e => e.Movie.Played);
        var movie=entry.Movies[0];
        void Browse()
        {
            var preferred = resume?.Episode.Season ?? seasons.First(s => s.Episodes.Any(e => MatchesTab(e.Movie))).Number;
            history.Push(route with { Offset=scroll.Offset.Y });
            Navigate(new(Page.Library,LocalShow:entry.Id,SeasonNumber:preferred));
        }
        var available = entry.IsShow || File.Exists(movie.Path);
        var scene = art.Picture(entry.Film?.Background,0,true,720,entry.Name);
        var layers = Layers(scene,new Border { Background = VerticalFade((0,"#1705080D"),(.50,"#0905080D"),(1,"#8E05080D")) });
        var overlay = Brush("#D80A0B0F");
        var info = entry.IsShow ? Format.Join(detail,entry.SeasonSummary,
            total == 1 ? "1 episode" : $"{total} episodes") : Format.Join(detail,Media.Extension(movie.Path).ToUpperInvariant(),Format.Bytes(movie.Bytes));
        if (entry.IsShow)
        {
            var badge = Box(Row(6,IconOf("tv",13),Txt("TV Show",11,Ink,SemiBold)),overlay,6,7);
            layers.Children.Add(badge.Align(HorizontalAlignment.Left,VerticalAlignment.Top).MarginOf(11,11,0,0));
        }
        else if (available)
        {
            var circle = Box(IconOf("play",18).Centered(),Brush("#A9090B0E"),0,24,Hairline);
            circle.Width=circle.Height=46;
            layers.Children.Add(circle.Centered());
        }
        var status = entry.IsShow ? resume != null ? $"{resume.Episode.Code} in progress" : watched == total ? "Watched" : ""
            : !available ? "File missing" : movie.Resume ? TimeLeft(movie) : movie.Finished ? "Watched" : "";
        bool started = !entry.IsShow && movie.Resume;
        if (status != "") layers.Children.Add(Chip(status,available ? Ink : Bad,overlay)
            .Align(HorizontalAlignment.Right,VerticalAlignment.Bottom).MarginOf(0,0,11,started ? 23 : 11));
        if (started)
        {
            var progress=Bar(movie.Progress);
            progress.Height=4;
            progress.Background=Brush("#50FFFFFF");
            layers.Children.Add(progress.Align(HorizontalAlignment.Stretch,VerticalAlignment.Bottom).MarginOf(12,0,12,10));
        }
        var top=Box(layers,Tile,0,14,Hairline);
        top.ClipToBounds=true;
        top.Height=height;
        var text=Stack(5,Txt(entry.Name,15,Ink,SemiBold),Txt(info,12.5,Dim));
        var data=Columns("*,Auto",10,text,entry.IsShow ? IconOf("next",16,Dim) : new Border { Width=32 });
        var button=Click(Stack(10,top,data),entry.IsShow ? "Browse " + entry.Name : movie.Resume ? "Resume" : "Play",
            () => { if (entry.IsShow) Browse(); else Play(movie); }).Align(HorizontalAlignment.Stretch);
        button.Hint(entry.IsShow ? $"Browse seasons of {entry.Name}" : movie.Path);
        button.IsEnabled=available;
        if (entry.IsShow)
        {
            button.ContextMenu = RemovalMenu(entry);
            return button;
        }
        var options=Tool("dots","Video options",() => VideoOptions(movie,null))
            .Align(HorizontalAlignment.Right,VerticalAlignment.Bottom).MarginOf(0,0,0,6);
        return Layers(button,options);
    }

    private ContextMenu RemovalMenu(LocalEntry show, LocalSeason? selected = null)
    {
        var menu = new ContextMenu();
        void Add(string label, LocalSeason? season)
        {
            var item = new MenuItem { Header = label };
            item.Click += (_,_) => ConfirmRemoval(new LibraryRemoval(show,season));
            menu.Items.Add(item);
        }
        if (selected != null) Add($"Remove {selected.Name}…",selected);
        else foreach (var season in show.Seasons) Add($"Remove {season.Name}…",season);
        menu.Items.Add(new Separator());
        Add("Remove entire show…",null);
        return menu;
    }

    private Control LocalShowView(LocalEntry show)
    {
        var seasons=show.Seasons;
        int index=Math.Max(0,Array.FindIndex(seasons,s => s.Number == route.SeasonNumber));
        var season=seasons[index];
        if (route.SeasonNumber != season.Number) route=route with {SeasonNumber=season.Number};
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
        var progress = Bar((double)season.Watched / Math.Max(season.Count,1));
        progress.Width=110; progress.Height=4; progress.Background=Brush("#50FFFFFF");
        var numbers = Row(12,picker,Txt($"{season.Watched} of {season.Count} watched",13,Soft),progress);
        var actions = Row(10,play,add);
        if (show.Film is {} film) actions.Children.Add(Btn("Show details",() => OpenFilm(film),style:"ghost",tint:Soft));
        var menu = RemovalMenu(show,season);
        menu.Placement = PlacementMode.Bottom;
        var remove = Btn("Remove",menu.Open,"trash","ghost",Soft).Hint("Remove a season or the entire show from your library");
        remove.ContextMenu = menu;
        actions.Children.Add(remove);
        var name=Display(show.Name,Usable < 700 ? 36 : 42,2).Hint(show.Name);
        name.MaxWidth=550;
        var top=Stack(13,Row(7,IconOf("pc",15,Accent),Eyebrow("On This PC",Accent)),name.StartAt(),numbers,actions.MarginOf(0,7,0,0));
        top.MarginOf(Gutter,ToolbarHeight+16,Gutter,14);
        var banner = Layers(Backdrop(show.Film,true,show.Name),top).MarginOf(-Gutter,0,-Gutter,0);
        var list=Stack();
        foreach (var item in season.Episodes)
        {
            if (list.Children.Count>0) list.Children.Add(new Border { Height=1,Background=Rim }.MarginOf(76,0,0,0));
            list.Children.Add(EpisodeRow(item,() => PlayQueue(season.Playlist(item))));
        }
        return Stack(20,banner,QueueBar(),list);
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

    private Control EpisodeRow(LocalEpisode item,Action playFromHere)
    {
        var movie = item.Movie;
        var present = File.Exists(movie.Path);
        var active = movie.Resume && present;
        var name = string.IsNullOrWhiteSpace(item.Episode.Name) ? $"Episode {item.Episode.Number}" : item.Episode.Name;
        var number=Box(Txt(item.Episode.Number.ToString("D2"),18,active ? Accent : Dim,SemiBold).Centered(),
            active ? Brush("#28FF794B") : Brush("#10FFFFFF"),0,12);
        number.Width=number.Height=44;
        var subtitle=Row(10);
        if (!present) subtitle.Children.Add(Txt("File missing",12.5,Bad));
        else if (movie.Finished) subtitle.Children.Add(Row(5,IconOf("check",13,Good),Txt("Watched",12.5,Good,Medium)));
        else if (active) subtitle.Children.Add(Txt(TimeLeft(movie),12.5,Accent,Medium));
        subtitle.Children.Add(Txt(Format.Join(Media.Extension(movie.Path).ToUpperInvariant(),Format.Bytes(movie.Bytes)),12.5,Dim));
        var info=Stack(6,Txt(name,15,Ink,SemiBold),subtitle);
        var play=Btn(active ? "Resume" : "Play",() => Play(movie),"play",active ? "primary" : "");
        play.IsEnabled=present;
        var menu=Tool("dots","Video options",() => VideoOptions(movie,playFromHere));
        var actions=Row(12);
        if (active)
        {
            var bar=Bar(movie.Progress);
            bar.Height=4; bar.Width=Math.Clamp(Usable*.14,70,160);
            actions.Children.Add(bar);
        }
        actions.Children.AddRange([play,menu]);
        var row=Columns("Auto,*,Auto",16,number,info.Align(HorizontalAlignment.Stretch),actions);
        return Box(row,active ? Brush("#10FF794B") : null,14,14).Hint(movie.Path);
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
        var remove=Btn("Remove from library",() => ConfirmRemoval(new(movie)),"trash","ghost",Bad);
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

    private void ConfirmRemoval(LibraryRemoval target)
    {
        var count=target.Movies.Count;
        void Remove(bool recycle)
        {
            if (playerHost.IsVisible) { Toast("Close the player before removing videos."); return; }
            try
            {
                if (!session.RemoveFromLibrary(target,recycle ? MoveToRecycleBin : null)) return;
                if (recycle)
                {
                    var moved = target.VerifiedCount == 1 ? "1 file" : $"{target.VerifiedCount} files";
                    Toast(target.VerifiedCount == count ? $"{moved} removed from this PC" : $"{count} entries removed, {moved} removed from this PC");
                }
                else Toast(count == 1 ? "Removed from library" : $"{count} videos removed from library");
            }
            catch (OperationCanceledException) { }
            catch (Exception ex) { Toast(UserError.Explain(ex)); }
            finally { Dismiss(); }
        }
        var cancel=Btn("Cancel",Dismiss);
        var actions=Row(9,cancel,Btn("Remove only",() => Remove(false))).EndAt();
        if (target.CanRecycle)
            actions.Children.Add(Btn("Move to Recycle Bin",() => Remove(true),"trash",tint:Bad));
        string choice;
        if (!target.CanRecycle)
            choice = count == 1 ? "Spool can’t verify this file, so you can only remove its library entry."
                : "Spool can’t verify these files, so only library removal is available.";
        else
        {
            choice = target.VerifiedCount == count
                ? $"Choose “Remove only” to keep the {(count == 1 ? "file" : "files")} on your PC."
                : $"Spool verified {target.VerifiedCount} of {count} files. “Move to Recycle Bin” moves only those files. “Remove only” keeps them all. Both choices clear all {count} entries.";
            choice += " Windows will warn you if a file can’t go in the Recycle Bin.";
        }
        Modal(target.Question,Stack(14,Copy(target.Detail,Ink),
            Copy(choice),Copy("Removal clears playback progress and queue entries. TorBox is unaffected.",Dim),actions),560,cancel);
    }

    private Control SettingsView()
    {
        var account=session.Account;
        var action = account == null ? Btn("Connect account",() => SignIn(),"box","primary") :
            Btn("Disconnect",() => Ask("Disconnect TorBox?","Spool will remove the saved login and pause TorBox transfers on this PC. Your videos stay in place.",
            "Disconnect",session.Disconnect));
        action.IsEnabled=!session.Connecting;
        var identity=account?.Email is { Length: > 0 } email ? email : "TorBox account";
        var status=account != null
            ? Row(7,Box(new Border {Width=7,Height=7},Good,0,4).Centered(),Txt("Connected to TorBox",13,Soft))
            : Row(0,Txt(session.Connecting ? "Connecting…" : "Connect to download torrents and web links.",13,Soft));
        var details=Stack(6,Txt(identity,17,Ink,SemiBold).Hint(identity),status);
        var avatar=Box(IconOf("box",24,Accent),Brush("#452A22"),13,15,Brush("#35FF794B"));
        var access=Stack(15,Columns("Auto,*,Auto",16,avatar.Centered(),details,action));
        if (session.AccountIssue != null) access.Children.Add(Copy(session.AccountIssue,Bad));
        if (account == null && session.Remembered && !session.Connecting)
            access.Children.Add(Btn("Remove saved login",() => Ask("Remove saved login?",
                "Remove the saved TorBox key from this PC. Your downloads stay in place.","Remove login",session.Disconnect)).StartAt());
        static Control Section(string title, string icon, Control content) =>
            Stack(11,Row(9,IconOf(icon,17,Soft),Txt(title,17,Ink,SemiBold)),Box(content,Tile,18,14,Rim));
        static Control Setting(CheckBox check, string hint)
        {
            check.FontWeight=SemiBold;
            check.Foreground=Ink;
            return Stack(1,check,Copy(hint,Soft).MarginOf(30,0,0,0));
        }
        static Control Divider() => new Border { Background=Rim, Height=1 };
        var security = Stack(13);
        if (account != null)
        {
            var keep = new CheckBox { Content="Remember me on this PC", IsChecked=session.Remembered, Foreground=Soft }
                .Named("Remember me on this PC");
            keep.Click += (_,_) =>
            {
                try { session.SetRemembered(keep.IsChecked == true); }
                catch (Exception ex) { keep.IsChecked=session.Remembered; Toast(UserError.Explain(ex)); }
            };
            security.Children.Add(Setting(keep,session.Remembered ?
                "Windows encrypts your key for this Windows account. Turn this off to remove it now." :
                "Session only. Spool forgets your key when you quit."));
            security.Children.Add(Divider());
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
        security.Children.Add(Setting(requireHello,helloAvailable ?
            "Use Windows Hello before opening your library or restoring TorBox." :
            "The Windows Hello app lock requires Windows 11."));
        var folder = Stack(6,Txt("Download folder",14,Ink,SemiBold),Txt(State.Folder,13,Soft,Normal,true,3).Hint(State.Folder));
        var change = Btn("Change folder",() => _ = ChooseFolder(),"folder");
        var automatic = new CheckBox { Content="Save videos to this PC when they’re ready on TorBox", IsChecked=State.Automatic };
        automatic.IsCheckedChanged += (_,_) => { State.Automatic=automatic.IsChecked == true; session.Save(false); };
        const string cleanupLabel = "Delete from TorBox after download";
        var cleanup = new CheckBox { Content=cleanupLabel, IsChecked=session.AutoDeleteFromTorBox,
            IsEnabled=account != null, Foreground=Soft }.Named(cleanupLabel);
        cleanup.Click += (_,_) =>
        {
            session.AutoDeleteFromTorBox = cleanup.IsChecked == true;
            cleanup.IsChecked = session.AutoDeleteFromTorBox;
        };
        var cleanupInfo = account == null ? "Connect TorBox to set this for your account." :
            "Once every main video is saved on this PC, Spool permanently deletes the entire TorBox item, including extras and subtitles.";
        var open=Tool("open","Open download folder",() => ShowFolder(State.Folder));
        var storage=Stack(13,Columns("*,Auto",18,folder,Row(9,open,change)),Divider(),
            Setting(automatic,"Applies to new downloads. You can choose which files to save when several match."),
            Divider(),Setting(cleanup,cleanupInfo));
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
        var video=Setting(software,"Try this if a video has sound but no picture. The change applies the next time you open a video.");
        var about=Stack(11,Txt("Spool for Windows  ·  1.6.0",16,Ink,SemiBold),
            Copy("Search uses Cinemeta and Internet Archive. Opening a title queries Torrentio. When connected, Spool checks torrent hashes with TorBox. Only download media you have permission to use.",Dim),
            Row(10,Btn("Keyboard shortcuts",Shortcuts,"pc"),Btn("Acknowledgements",Notices,"file","ghost",Soft)));
        return Stack(23,Heading("Settings"),Box(access,Gradient((0,"#2E2121"),(.55,"#181A20")),20,14,Rim),
            Section("Security","shield",security),Section("Downloads","download",storage),
            Section("Playback","pc",video),Section("About Spool","info",about));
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
