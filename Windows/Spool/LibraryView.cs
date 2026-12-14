using System.Diagnostics;

namespace Spool;

internal sealed partial class MainWindow
{
    private int mediaTab;
    private string libraryQuery = "";

    private Control LibraryView()
    {
        var header = Heading("On This PC",Row(9,Btn("Open folder",() => ShowFolder(State.Folder),"folder"),
            Btn("Open video",() => _ = PickFiles(),"plus","primary")));
        if (State.Movies.Count == 0) return Stack(24,header,Empty("play","Your offline library",
            "Save a video from Downloads or drop a local file here to watch it. Spool remembers where you left off.",
            Btn("Choose videos",() => _ = PickFiles(),"folder")));
        var filter=new TextBox { Text=libraryQuery,Watermark="Find a video",MaxLength=240,Width=192,
            InnerLeftContent=IconOf("search",15,Dim).MarginOf(10,0,0,0) }.Named("Find a video");
        var tabs=Tabs(["All","In progress","Watched"],mediaTab,i => { mediaTab=i; Draw(); });
        var items = new Border();
        var stack = Stack(19,header,Columns("*,Auto",10,tabs,filter),items);
        void Refresh()
        {
            var list = Stack(12);
            var movies = State.Movies.Where(m => (mediaTab == 0 || (mediaTab == 1 ? m.Resume : m.Finished)) &&
                m.Name.Contains(libraryQuery.Trim(),StringComparison.OrdinalIgnoreCase)).OrderByDescending(m => m.Played);
            foreach (var movie in movies)
            {
                bool present = File.Exists(movie.Path);
                var artView=art.Picture(movie.Selection.Film?.Poster,8);
                artView.Width=62; artView.Height=86;
                string status=movie.Finished ? "Watched" : movie.Resume ? Format.Time(movie.Duration-movie.Position) + " left" : "";
                var meta=Format.Join(Media.Extension(movie.Path).ToUpperInvariant(),Format.Bytes(movie.Bytes),status);
                var info=Stack(7,Txt(movie.Name,16,Ink,SemiBold).Hint(movie.Name),Txt(meta,12.5,Dim),
                    Txt(present ? movie.Path : "File missing · " + movie.Path,12,present ? Dim : Bad).Hint(movie.Path));
                if (movie.Resume) info.Children.Add(Bar(movie.Progress));
                var play=Btn(movie.Resume ? "Resume" : "Play",() => Play(movie),"play","primary");
                play.IsEnabled=present;
                var menu=Tool("dots","Video options",() => VideoOptions(movie));
                var data=Columns("Auto,*,Auto",15,artView,info.Align(HorizontalAlignment.Stretch),Row(9,play,menu));
                list.Children.Add(Box(data,Tile,14,12,Rim));
            }
            if (list.Children.Count == 0) list.Children.Add(Empty("search","No videos here","Try a different filter or open another video."));
            items.Child=list;
        }
        filter.TextChanged += (_,_) => { libraryQuery=filter.Text ?? ""; Refresh(); };
        Refresh();
        return stack;
    }
    private void VideoOptions(Movie movie)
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
            "The video will remain on disk. You can open it again at any time.","Remove",() => { State.Movies.Remove(movie); session.Save(); }),"close","ghost",Bad);
        Modal("Video options",Stack(13,Copy(movie.Name),restart,file,watched,remove),430);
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
        access.Children.Add(Copy("Spool protects the TorBox key with your Windows account. Temporary download links stay in memory.",Dim));
        var folder = Stack(9,Txt("Download folder",16,Ink,SemiBold),Txt(State.Folder,13,Soft,Normal,true,3).Hint(State.Folder),
            Txt("Changes apply to new transfers.",12,Dim));
        var change = Btn("Change folder",() => _ = ChooseFolder(),"folder");
        var automatic = new CheckBox { Content="Save videos to this PC when they’re ready on TorBox", IsChecked=State.Automatic, Foreground=Soft };
        automatic.IsCheckedChanged += (_,_) => { State.Automatic=automatic.IsChecked == true; session.Save(false); };
        var storage=Stack(15,Columns("*,Auto",18,folder,change),automatic,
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
        var about=Stack(11,Txt("Spool for Windows  ·  1.0.1",16,Ink,SemiBold),
            Copy("Search uses Cinemeta and Internet Archive. Opening a title queries Torrentio. When connected, Spool checks torrent hashes with TorBox. Only download media you have permission to use.",Dim),
            Row(10,Btn("Keyboard shortcuts",Shortcuts,"pc"),Btn("Acknowledgements",Notices,"file","ghost",Soft)));
        return Stack(18,Heading("Settings"),Box(access,Tile,21,13,Rim),Box(storage,Tile,21,13,Rim),Box(video,Tile,21,13,Rim),Box(about,Tile,21,13,Rim));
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
