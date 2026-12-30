using Avalonia.Interactivity;
using Avalonia.Platform;
using Avalonia.VisualTree;
using System.Diagnostics;

namespace Spool;

internal enum Page { Discover, Movies, Shows, Watchlist, Downloads, Library, Settings, Search, Detail }
internal sealed record Route(Page Page, string Query = "", Film? Film = null, double Offset = 0,
    string? LocalShow = null, int? SeasonNumber = null, Episode? Requested = null);

internal sealed partial class MainWindow : Window
{
    private readonly Network network;
    private readonly bool silent;
    private readonly Session session;
    private Library State => session.Library;
    private readonly Artwork art;
    private readonly CancellationTokenSource lifetime = new();
    internal CancellationToken Lifetime => lifetime.Token;
    private readonly Border sidebar = new(), main = new(), overlay = new(), playerHost = new(), toast = new();
    private readonly ScrollViewer scroll;
    private readonly TextBox search;
    private readonly Button backButton;
    private readonly Button clearButton;
    private readonly TextBlock shortcut;
    private readonly Control shell, workspace;
    private readonly bool helloAvailable;
    private readonly Stack<Route> history = new();
    private Route route = new(Page.Discover);
    private CancellationTokenSource loading = new(), typing = new(), dialog = new(), notification = new();
    private readonly DispatcherTimer polling = new() { Interval=TimeSpan.FromSeconds(12) };
    private readonly DispatcherTimer catalogClock = new() { Interval=TimeSpan.FromMinutes(1) };
    private readonly DispatcherTimer resize = new() { Interval=TimeSpan.FromMilliseconds(120) };
    private const int RailWidth = 212, Gutter = 36, ToolbarHeight = 80;
    private readonly Border toolbarShade = new() { Background=Bg, IsHitTestVisible=false };
    private bool Immersive => route.Page is Page.Discover or Page.Detail || route is { Page:Page.Library,LocalShow:not null };
    private double Usable => Math.Max(520,ClientSize.Width - RailWidth - 2 * Gutter);
    private int CountAcross => Math.Clamp((int)((Usable + 16) / 165),3,10);
    private bool settingSearch, started, closing, finished, drawScheduled;
    private readonly string[] args;
    private string? sidebarSignature;
    private readonly Dictionary<Guid,Action> progressViews = [];

    public MainWindow(Network network, string directory, string[] arguments, ICredentials? credentials = null, bool silent = false,
        Func<string,Task<bool>>? verify = null)
    {
        this.network = network;
        this.silent = silent;
        args = arguments;
        helloAvailable = verify != null || OperatingSystem.IsWindowsVersionAtLeast(10,0,22000);
        // Temporary smoke profiles never read or change real Windows preferences.
        var preference = helloAvailable && directory == LibraryStore.DefaultDirectory ? new WindowsLaunchPreference() : null;
        session = new Session(network,new LibraryStore(directory),credentials ?? new WindowsCredentials(directory),
            verify ?? VerifyWithHello,preference);
        art = new(network,directory);
        Title = "Spool";
        Icon = new WindowIcon(AssetLoader.Open(new Uri("avares://Spool/Assets/Spool.ico")));
        Background = Bg;
        FontSize = 14;
        Width = 1290; Height = 842; MinWidth = 880; MinHeight = 500;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        if (Screens.Primary is { } screen)
        {
            Width = Math.Min(Width,Math.Max(MinWidth,screen.WorkingArea.Width / screen.Scaling - 52));
            Height = Math.Min(Height,Math.Max(MinHeight,screen.WorkingArea.Height / screen.Scaling - 76));
        }
        search = new TextBox { Watermark="Search movies and TV shows",MaxWidth=500, Height=42, MaxLength=32768,
            HorizontalAlignment=HorizontalAlignment.Stretch,InnerLeftContent=IconOf("search",18,Dim).MarginOf(13,0,0,0) };
        search.Classes.Add("search");
        search.Named("Search movies and TV shows");
        shortcut = Txt("Ctrl K",11,Dim,Medium);
        clearButton = Tool("close","Clear search",() => { search.Text=""; search.Focus(); },"ghost",15);
        search.InnerRightContent = Layers(Box(shortcut,Brush("#990D0E12"),5,6,Hairline).Centered(),clearButton).MarginOf(2,0,9,0);
        clearButton.IsVisible=false;
        search.TextChanged += (_,_) => SearchChanged();
        search.KeyDown += (_,e) =>
        {
            if (e.Key == Key.Enter) { e.Handled = true; typing.Cancel(); SearchNow(); }
            else if (e.Key == Key.Escape) { e.Handled = true; search.Text = ""; Focus(); }
        };
        backButton = Tool("left","Back  (Alt+Left)",Back,"ghost",21);
        backButton.IsVisible=false;
        var searchBar = Columns("Auto,*",0,backButton,search);
        searchBar.MaxWidth=540;
        searchBar.HorizontalAlignment=HorizontalAlignment.Left;
        searchBar.Width=410;
        var add = Btn("Add link",() => AddLink(),"plus","glass",Ink,13.5);
        add.Height=40;
        add.Hint("Add a magnet, torrent or direct link  (Ctrl+L)");
        var actions = Row(12,catalogStatus,add);
        var bar = Columns("*,Auto",14,searchBar,actions).MarginOf(Gutter,0,Gutter,0);
        bar.VerticalAlignment=VerticalAlignment.Center;
        void SizeSearch() => searchBar.Width=Math.Clamp(bar.Bounds.Width - actions.Bounds.Width - 14,227,410);
        bar.SizeChanged += (_,_) => SizeSearch();
        actions.SizeChanged += (_,_) => SizeSearch();
        scroll = Scroll(main);
        var toolbar = Layers(toolbarShade,bar).Align(HorizontalAlignment.Stretch,VerticalAlignment.Top);
        toolbar.Height = ToolbarHeight;
        scroll.ScrollChanged += (_,_) => ShadeToolbar();
        sidebar.Background = Side;
        sidebar.BorderBrush = Brush("#1AFFFFFF");
        sidebar.BorderThickness = new Thickness(0,0,1,0);
        shell = Columns($"{RailWidth},*",0,sidebar,Layers(scroll,toolbar));
        overlay.IsVisible = playerHost.IsVisible = toast.IsVisible = false;
        toast.IsHitTestVisible = false;
        toast.Align(HorizontalAlignment.Center,VerticalAlignment.Bottom).MarginOf(22,0,22,30);
        workspace = Box(Layers(shell,playerHost,overlay,toast),Bg);
        Content = session.Lock.Locked ? UnlockView() : workspace;
        session.Changed += Update;
        browse.Changed += () =>
        {
            if (route.Page is Page.Discover or Page.Movies or Page.Shows) Redraw();
        };
        catalogClock.Tick += (_,_) => RefreshCatalog();
        Activated += (_,_) => RefreshCatalog();
        PropertyChanged += (_,e) =>
        {
            if (e.Property == WindowStateProperty && e.OldValue is WindowState.Minimized) RefreshCatalog(true);
        };
        session.Notification += Toast;
        session.ProgressChanged += t => { if (progressViews.TryGetValue(t.Id,out var view)) view(); };
        polling.Tick += async (_,_) =>
        {
            if (session.Tracked.Any(p => p.Automatic) || route.Page == Page.Downloads && session.Items.Any(i => !i.Ready && !i.Stopped))
                await session.Refresh();
        };
        resize.Tick += (_,_) =>
        {
            resize.Stop();
            Sidebar();
            if (route.Page is Page.Discover or Page.Search or Page.Movies or Page.Shows or Page.Watchlist or Page.Detail or Page.Library) Redraw();
        };
        SizeChanged += (_,_) => { if (started && !playerHost.IsVisible) { resize.Stop(); resize.Start(); } };
        AddHandler(KeyDownEvent,Shortcut,RoutingStrategies.Tunnel);
        AddHandler(DragDrop.DragOverEvent,(_,e) =>
        {
            e.DragEffects = started && e.DataTransfer.TryGetFiles()?.Any() == true ? DragDropEffects.Copy : DragDropEffects.None;
            e.Handled = true;
        });
        AddHandler(DragDrop.DropEvent,(_,e) =>
        {
            if (!started) { e.Handled=true; return; }
            var files = e.DataTransfer.TryGetFiles()?.Select(f => f.TryGetLocalPath()).OfType<string>().ToArray();
            if (files?.Length > 0) Receive(files);
            e.Handled = true;
        });
        Opened += async (_,_) => await Start();
        Closing += ClosingWindow;
        Closed += (_,_) => network.Dispose();
    }

    private Control UnlockView(string? message = null)
    {
        var hint = Copy(message ?? "Verify your identity with Windows Hello to open Spool.");
        hint.TextAlignment = TextAlignment.Center;
        var retry = Btn("Unlock Spool",() => _ = Start(),style:"primary");
        retry.IsDefault = true;
        retry.IsEnabled = message != null;
        var view = Stack(18,Logo().Centered(),Txt("Spool is locked",26,Ink,Bold).Centered(),hint,
            Row(10,Btn("Quit",Close),retry).Centered());
        view.Width = 380;
        return view.Centered();
    }

    private async Task Start()
    {
        if (started || closing || session.Lock.Verifying) return;
        if (session.Lock.Locked)
        {
            Content = UnlockView();
            try { await session.Unlock(Lifetime); }
            catch (Exception e)
            {
                if (!closing) Content = UnlockView(UserError.Explain(e));
                return;
            }
            if (closing || session.Lock.Locked) return;
            Content = workspace;
        }
        started = true;
        DragDrop.SetAllowDrop(this,true);
        art.Prune();
        polling.Start();
        catalogClock.Start();
        RefreshCatalog();
        Draw();
        _ = session.Start();
        if (args.Length > 0) Dispatcher.UIThread.Post(() => Receive(args));
    }
    private async void ClosingWindow(object? sender, WindowClosingEventArgs args)
    {
        if (finished) return;
        args.Cancel = true;
        if (closing) return;
        closing = true;
        resize.Stop();
        polling.Stop();
        catalogClock.Stop();
        lifetime.Cancel(); typing.Cancel(); loading.Cancel(); dialog.Cancel(); notification.Cancel();
        try
        {
            if (playerHost.IsVisible) await StopPlayback();
            if (started) await session.Shutdown();
        }
        finally { finished = true; Dispatcher.UIThread.Post(Close); }
    }
    private void Update()
    {
        if (!started || closing) return;
        Sidebar();
        if (route.Page is Page.Downloads or Page.Settings or Page.Library) Redraw();
    }
    private void Redraw()
    {
        if (drawScheduled || closing) return;
        drawScheduled = true;
        Dispatcher.UIThread.Post(() =>
        {
            drawScheduled = false;
            if (!closing) Draw(scroll.Offset.Y);
        },DispatcherPriority.Background);
    }
    private void ShadeToolbar() =>
        toolbarShade.Opacity = Immersive ? Math.Clamp(scroll.Offset.Y / 64,0,1) : 1;

    private void Draw(double offset = 0)
    {
        progressViews.Clear();
        UpdateCatalogStatus();
        Sidebar();
        main.Child = route.Page switch
        {
            Page.Movies => BrowseView(Kind.Movie),
            Page.Shows => BrowseView(Kind.Series),
            Page.Search => SearchView(),
            Page.Detail => DetailView(route.Film!),
            Page.Watchlist => WatchlistView(),
            Page.Settings => SettingsView(),
            Page.Downloads => DownloadsView(),
            Page.Library => LibraryView(ref offset),
            _ => DiscoverView()
        };
        backButton.IsVisible = history.Count > 0;
        backButton.Margin = new Thickness(0,0,backButton.IsVisible ? 10 : 0,0);
        main.Padding = new Thickness(Gutter,Immersive ? 0 : ToolbarHeight + 4,Gutter,44);
        scroll.Offset = new Vector(0,offset);
        ShadeToolbar();
    }
    private void Go(Page page, string query = "", Film? film = null, bool push = false, Episode? requested = null)
    {
        if (push && !(page == Page.Search && route.Page == Page.Search)) history.Push(route with { Offset=scroll.Offset.Y });
        if (!push) history.Clear();
        Navigate(new(page,query,film,Requested:requested));
    }
    private void Navigate(Route next)
    {
        // Cancelled requests don't redraw this page. Never reuse their loading
        // state when a quick edit or Back returns to the same query.
        if (route.Page == Page.Search)
            foreach (var key in searches.Where(pair => pair.Value.Loading || pair.Value.Error != null)
                                        .Select(pair => pair.Key).ToArray())
                searches.Remove(key);
        loading.Cancel();
        loading.Dispose();
        loading = new();
        route = next;
        var target = next.Page == Page.Search ? next.Query : "";
        if (search.Text != target)
        {
            settingSearch = true;
            search.Text = target;
            settingSearch = false;
        }
        if (route.Page == Page.Detail) StartDetails(next.Film!);
        Draw(next.Offset);
        if (next.Page == Page.Downloads && session.Account != null) _ = session.Refresh();
    }
    private void Back()
    {
        if (overlay.IsVisible) { Dismiss(); return; }
        if (playerHost.IsVisible) { _ = StopPlayback(); return; }
        if (history.TryPop(out var last)) Navigate(last);
    }
    private void Sidebar()
    {
        bool shortWindow = ClientSize.Height < 600;
        var selected = route.Page == Page.Detail && history.TryPeek(out var origin) ? origin.Page : route.Page;
        var state = $"{selected}/{shortWindow}/{session.Active}/{session.Account?.Id}/{session.AccountIssue}/{session.Connecting}";
        if (state == sidebarSignature) return;
        sidebarSignature=state;
        var brand = Row(8,Logo(),Display("Spool",26)).MarginOf(10,5,0,shortWindow ? 7 : 24);
        var list = Stack(shortWindow ? 2 : 4,Click(brand,"Spool home",() => Go(Page.Discover)));
        void Label(string name) => list.Children.Add(Eyebrow(name).MarginOf(13,shortWindow ? 9 : 16,0,shortWindow ? 4 : 9));
        Button Nav(string name,string icon,Page page)
        {
            var active = selected == page;
            var color = active ? Ink : Soft;
            var label = Columns("Auto,*,Auto",13,IconOf(icon,19,active ? Accent : Soft),Txt(name,14.5,color,active?SemiBold:Medium),
                page == Page.Downloads && session.Active > 0 ? Chip(session.Active.ToString(),Dark,Accent) : new Border());
            var button = Click(label,name,() => Go(page),active ? "chosen" : "ghost");
            button.HorizontalAlignment = HorizontalAlignment.Stretch;
            button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            button.Padding = new Thickness(13,shortWindow ? 7 : 10);
            button.Height = shortWindow ? 36 : 43;
            return button;
        }
        Label("Browse");
        list.Children.Add(Nav("Discover","discover",Page.Discover));
        list.Children.Add(Nav("Movies","movies",Page.Movies));
        list.Children.Add(Nav("TV Shows","tv",Page.Shows));
        Label("Library");
        list.Children.Add(Nav("Watchlist","bookmark",Page.Watchlist));
        list.Children.Add(Nav("Downloads","download",Page.Downloads));
        list.Children.Add(Nav("On This PC","pc",Page.Library));
        var signedIn = session.Account != null;
        var action = signedIn ? "Connected" : session.Connecting ? "Connecting…" : session.AccountIssue == null ? "Connect account" : "Reconnect";
        var status = Row(6);
        if (signedIn) status.Children.Add(Box(new Border { Width=6,Height=6 },Good,0,3).Centered());
        status.Children.Add(Txt(action,12,signedIn ? Soft : Accent,Medium));
        var info = Stack(4,Txt("TorBox",14,Ink,SemiBold),status);
        var account = Click(Box(Columns("Auto,*,Auto",10,Box(IconOf("box",19,Ink),Raised,8,11),info,IconOf("next",13,Dim)),
            null,8), "TorBox " + action,() => { if (signedIn) Go(Page.Settings); else SignIn(); });
        account.HorizontalAlignment=HorizontalAlignment.Stretch;
        var bottom = Stack(shortWindow ? 5 : 12,Nav("Settings","settings",Page.Settings),new Border { Background=Rim,Height=1 }.MarginOf(9,0,9,0),account);
        sidebar.Child=Rows("*,Auto",12,Scroll(list),bottom).MarginOf(14,shortWindow ? 12 : 20,14,shortWindow ? 8 : 16);
    }
    private async void Toast(string message)
    {
        if (closing) return;
        notification.Cancel();
        notification = new();
        var ct = notification.Token;
        toast.Child = Box(Copy(message,Ink,4),Brush("#303037"),14,10,Brush("#484850"));
        toast.MaxWidth=550;
        toast.IsVisible = true;
        try { await Task.Delay(4300,ct); toast.IsVisible = false; }
        catch (OperationCanceledException) { }
    }

    private async void SearchChanged()
    {
        string input = search.Text?.Trim() ?? "";
        clearButton.IsVisible = input.Length > 0;
        shortcut.IsVisible = !clearButton.IsVisible;
        if (settingSearch || !started || closing) return;
        typing.Cancel();
        typing = new();
        if (input == "")
        {
            if (route.Page == Page.Search) Back();
            return;
        }
        if (input == route.Query || !session.IsTitleSearch(input)) return;
        try { await Task.Delay(340,typing.Token); SearchNow(); }
        catch (OperationCanceledException) { }
    }
    private void SearchNow()
    {
        var input = search.Text?.Trim() ?? "";
        if (input == "" || overlay.IsVisible || playerHost.IsVisible) return;
        if (!session.IsTitleSearch(input)) { AddLink(input); return; }
        if (input != route.Query) { searchTab = 0; Go(Page.Search,input,push:true); }
    }
    private void Shortcut(object? sender, KeyEventArgs e)
    {
        if (!started || closing) return;
        if (overlay.IsVisible)
        {
            if (e.Key == Key.Escape) { Dismiss(); e.Handled=true; }
            return;
        }
        if (playerHost.IsVisible) { PlayerKey(e); return; }
        if (e.Key == Key.Left && e.KeyModifiers == KeyModifiers.Alt) { Back(); e.Handled = true; return; }
        if (e.Key == Key.Escape && !search.IsFocused && history.Count > 0) { Back(); e.Handled=true; return; }
        if (e.KeyModifiers != KeyModifiers.Control) return;
        switch (e.Key)
        {
            case Key.K: case Key.F: search.Focus(); search.SelectAll(); break;
            case Key.L: AddLink(); break;
            case Key.O: _ = PickFiles(); break;
            case Key.OemComma: Go(Page.Settings); break;
            case >= Key.D1 and <= Key.D6: Go((Page)(e.Key - Key.D1)); break;
            default: return;
        }
        e.Handled=true;
    }
    private static FilePickerFileType FileType(string label, IEnumerable<string> extensions) =>
        new(label) { Patterns=extensions.Select(e => "*." + e).ToArray() };
    private async Task PickFiles(bool torrentsOnly = false)
    {
        try
        {
            var videos = FileType("Videos",Media.Videos);
            var torrents = FileType("BitTorrent files",["torrent"]);
            var files = await StorageProvider.OpenFilePickerAsync(new()
            {
                Title=torrentsOnly ? "Open torrent" : "Open videos or a torrent", AllowMultiple=!torrentsOnly,
                FileTypeFilter=torrentsOnly ? [torrents] : [FileType("Videos or torrents",[.. Media.Videos,"torrent"]),videos,torrents]
            });
            if (files.Count != 0) Receive(files.Select(f => f.TryGetLocalPath()).OfType<string>().ToArray());
        }
        catch (Exception ex) { Toast(UserError.Explain(ex)); }
    }
    internal async void Receive(string[] files)
    {
        if (closing) return;
        if (WindowState == WindowState.Minimized) WindowState=WindowState.Normal;
        if (!silent) Activate();
        if (!started) return;
        if (files.Length == 0) { RefreshCatalog(true); return; }
        try
        {
            if (playerHost.IsVisible) await StopPlayback();
            if (overlay.IsVisible) Dismiss();
            var local = files.Where(f => !string.IsNullOrWhiteSpace(f) && Path.IsPathFullyQualified(f) && File.Exists(f)).ToArray();
            if (local.Length == 1 && Media.Extension(local[0]) == "torrent")
            {
                var input = Source.File(local[0]);
                Confirm(new(input,input.Description,"Local file"),new());
                return;
            }
            var playable = local.Where(Media.Video).ToArray();
            if (playable.Length == 0) { Toast("Open a local video or one .torrent file at a time."); return; }
            Movie? first = null;
            foreach (var file in playable)
            {
                var movie = State.Import(file);
                first ??= movie;
            }
            session.Save();
            Go(Page.Library);
            if (playable.Length == 1) Play(first!);
            else Toast($"Added {playable.Length} videos to On This PC.");
        }
        catch (Exception ex) { Toast(UserError.Explain(ex)); }
    }
    private void ShowFolder(string path, bool select = false)
    {
        try
        {
            if (select && !File.Exists(path)) throw new UserError("This file is missing. Reconnect the drive or open it from its new location.");
            if (!select) Directory.CreateDirectory(path);
            Process.Start(new ProcessStartInfo("explorer.exe", (select ? "/select," : "") + "\"" + path.Replace("\"","") + "\"") { UseShellExecute=false });
        }
        catch (Exception ex) { Toast(UserError.Explain(ex)); }
    }
}
