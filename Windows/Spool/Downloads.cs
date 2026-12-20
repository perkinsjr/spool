namespace Spool;

internal sealed partial class MainWindow
{
    private bool toPc;
    private string downloadFilter = "";
    private void ShowTransfers()
    {
        toPc=true;
        downloadFilter="";
        Go(Page.Downloads);
    }
    private Control DownloadsView()
    {
        var refresh = Btn(session.Refreshing ? "Refreshing…" : "Refresh",() => _ = session.Refresh(),"refresh");
        refresh.IsEnabled = session.Account != null && !session.Refreshing;
        var location = Btn("Open folder",() => ShowFolder(State.Folder),"folder");
        var top = Stack(18,Heading("Downloads",toPc ? location : refresh));
        var tabs = Tabs(["TorBox",$"To PC ({session.Jobs.Count()})"],toPc ? 1 : 0,i => { toPc=i==1; downloadFilter=""; Draw(); });
        var filter = FilterField("Filter downloads",downloadFilter);
        var list = new Border();
        void UpdateList()
        {
            progressViews.Clear();
            list.Child = toPc ? Transfers() : RemoteItems();
        }
        filter.IsVisible = toPc || session.Account != null;
        filter.TextChanged += (_,_) =>
        {
            if ((filter.Text ?? "") == downloadFilter) return;
            downloadFilter=filter.Text ?? "";
            UpdateList();
        };
        top.Children.Add(Columns("*,Auto",12,tabs,filter));
        UpdateList();
        top.Children.Add(list);
        return top;
    }
    private bool MatchDownload(string name) => name.Contains(downloadFilter.Trim(),StringComparison.OrdinalIgnoreCase);
    private Control TransferArt(Film? film,string icon,IBrush color,IBrush surface)
    {
        if (film == null)
        {
            var tile = Box(IconOf(icon,22,color).Centered(),surface,0,14);
            tile.Width=tile.Height=50;
            return tile.Centered();
        }
        var poster=art.Picture(film.Poster,8);
        poster.Width=50; poster.Height=74;
        return poster.Centered();
    }

    private Control RemoteItems()
    {
        if (session.Account == null)
        {
            if (session.Connecting) return Busy().Centered().MarginOf(0,50,0,0);
            return Empty("cloud","Connect TorBox",session.AccountIssue ?? "Connect to see your cloud downloads and choose which videos to save on this PC.",
                Btn("Connect account",() => SignIn(),"box","primary"));
        }
        var list = Stack(11);
        if (session.CloudIssue != null) list.Children.Add(ErrorRow(session.CloudIssue,() => _ = session.Refresh()));
        foreach (var item in session.Items.Where(i => MatchDownload(i.Name) || i.Files.Any(f => MatchDownload(f.Name))))
        {
            var files = item.Files.Where(f => f.Savable).ToArray();
            var tracking = session.Tracked.Where(p => p.Item == item.Id).ToArray();
            var actions = Row(8);
            bool deleting = session.Deleting(item.Id);
            if (deleting) actions.Children.Add(Busy().Centered());
            if (!deleting && tracking.Length > 0)
                actions.Children.Add(Tool("close","Stop tracking this item",() => Ask("Stop tracking?",
                    "This stops the automatic save on this PC. The download stays on TorBox.","Stop tracking",() => session.StopTracking(item.Id))));
            if (!deleting && item.Ready && files.Length > 0)
            {
                if (files.Length == 1 && session.Saved(item,files[0]) is { } movie)
                    actions.Children.Add(Btn("Play",() => Play(movie),"play"));
                else if (files.All(f => session.Queued(item,f))) actions.Children.Add(Btn("View queue",ShowTransfers,"download"));
                else if (files.Length == 1)
                    actions.Children.Add(Btn("Save to PC",() => { session.SaveFiles(item,files); ShowTransfers(); },"download","primary"));
                else actions.Children.Add(Btn("Choose files",() => SelectFiles(item),"folder"));
            }
            if (!deleting) actions.Children.Add(Tool("trash","Delete from TorBox",() => ConfirmTorBoxDelete(item),color:Soft));
            string status = item.Ready && files.Length == 0 ? "No supported media" : item.Status;
            var meta = Format.Join(item.Id.Kind == CloudKind.Torrent ? "Torrent" : "Web download",
                item.Size > 0 ? Format.Bytes(item.Size) : null, item.Ready ? files.Length + (files.Length == 1 ? " file" : " files") :
                item.Speed > 0 ? Format.Bytes(item.Speed)+"/s" : null, tracking.Any(p => p.Automatic) ? "Auto-save on" : null);
            var title = Txt(item.Name,15,Ink,SemiBold).Hint(item.Name);
            var color = item.Stopped ? Bad : item.Ready ? Good : Accent;
            var surface = item.Stopped ? Brush("#392529") : item.Ready ? Brush("#19312C") : Brush("#35251F");
            var badge = Box(Row(5,IconOf(item.Stopped ? "warning" : item.Ready ? "check" : "download",13,color),
                Txt(status,12,color,SemiBold)),surface,0,14);
            badge.Padding = new Thickness(9,4);
            var details = Stack(9,title,Columns("Auto,*",10,badge,Txt(meta,12.5,Soft).Hint(meta)));
            if (!item.Ready && !item.Stopped && item.Progress > 0)
                details.Children.Add(Columns("*,Auto",14,Bar(item.Progress),Txt($"{item.Progress:P0}",13,Ink,SemiBold)));
            var cover = TransferArt(tracking.FirstOrDefault()?.Selection.Film,item.Id.Kind == CloudKind.Torrent ? "box" : "link",color,surface);
            list.Children.Add(Box(Columns("Auto,*,Auto",16,cover,details.Align(HorizontalAlignment.Stretch),actions),Tile,18,14,Rim));
        }
        if (session.More) list.Children.Add(Btn("Load older downloads",() => _ = session.Refresh(true)).Centered());
        if (list.Children.Count == 0)
        {
            if (session.Refreshing) list.Children.Add(Busy().Centered().MarginOf(0,42,0,0));
            else if (downloadFilter.Length > 0) list.Children.Add(Empty("search","No matches","Try a different filter."));
            else list.Children.Add(Empty("cloud","No downloads on TorBox","Search for a title or add a magnet, torrent or direct link.",
                Btn("Add link",() => AddLink(),"plus","primary")));
        }
        return list;
    }
    private void ConfirmTorBoxDelete(CloudItem item)
    {
        if (session.Account is not {} account) return;
        if (session.HasTransfers(item.Id))
        {
            Toast("Finish or cancel this item’s transfers in Downloads → To PC before deleting it from TorBox.");
            return;
        }
        Ask("Delete from TorBox?",
            $"This permanently removes “{item.Name}” and all its files from TorBox. Any pending save will stop. Files on this PC stay in place.",
            "Delete from TorBox",() => _ = session.DeleteFromTorBox(item,account));
    }

    private void SelectFiles(CloudItem item)
    {
        var options = item.Files.Where(f => f.Savable).OrderByDescending(f => f.Playable).ThenBy(f => f.Name,StringComparer.OrdinalIgnoreCase).ToArray();
        var chosen = new HashSet<CloudFile>();
        var filter = new TextBox { Watermark="Filter by filename or episode",MaxLength=220 }.Named("Filter files");
        var selections = Stack(4);
        var files = Scroll(selections);
        files.MaxHeight = Math.Clamp(ClientSize.Height-380,100,360);
        var count = Txt("",13,Soft);
        var save = Btn("Save to PC",() =>
        {
            session.SaveFiles(item,chosen.OrderBy(f => f.Name).ToArray());
            Dismiss();
            ShowTransfers();
        },"download","primary");
        void UpdateCount()
        {
            var total = chosen.Sum(f => (decimal)f.Size);
            count.Text=Format.Join($"{chosen.Count} selected",total > 0 ? Format.Bytes((long)Math.Min(total,long.MaxValue)) : null);
            save.IsEnabled=chosen.Count > 0;
        }
        bool Matches(CloudFile file) => file.Name.Contains(filter.Text?.Trim() ?? "",StringComparison.OrdinalIgnoreCase);
        bool Available(CloudFile file) => !session.Queued(item,file) && session.Saved(item,file) == null;
        int limit=125;
        void RefreshFiles()
        {
            selections.Children.Clear();
            var matched=options.Where(Matches).ToArray();
            foreach (var file in matched.Take(limit))
            {
                var check = new CheckBox { IsChecked=chosen.Contains(file),IsEnabled=Available(file),
                    HorizontalAlignment=HorizontalAlignment.Stretch,HorizontalContentAlignment=HorizontalAlignment.Stretch,
                    Padding=new Thickness(10,7),Content=Columns("*,Auto",10,Txt(file.Filename,13,Ink,Medium).Hint(file.Name),
                    Txt(!Available(file) ? "Saved or queued" : Format.Bytes(file.Size),12,Dim)) }.Named(file.Filename);
                check.IsCheckedChanged += (_,_) =>
                {
                    if (check.IsChecked == true) chosen.Add(file); else chosen.Remove(file);
                    UpdateCount();
                };
                selections.Children.Add(check);
            }
            if (matched.Length == 0) selections.Children.Add(Txt("No files match this filter.",13,Dim));
            if (matched.Length > limit) selections.Children.Add(Btn("Show more",() => { limit+=125; RefreshFiles(); }).Centered());
            UpdateCount();
        }
        filter.TextChanged += (_,_) => { limit=125; RefreshFiles(); };
        RefreshFiles();
        var all = Btn("Select matching videos",() =>
        {
            foreach (var file in options.Where(f => f.Playable && !f.Extra && Matches(f) && Available(f))) chosen.Add(file);
            RefreshFiles();
        },style:"ghost",tint:Accent);
        var clear = Btn("Clear",() => { chosen.Clear(); RefreshFiles(); },style:"ghost",tint:Soft);
        var content = Stack(12,Txt(item.Name,13,Soft,Medium,true,2),filter,Row(6,all,clear),files);
        if (session.AutoDeleteFromTorBox)
            content.Children.Add(Copy("Auto-delete is on. Once every main video is saved, TorBox will remove this entire item, including unselected extras and subtitles.",Dim));
        content.Children.Add(Columns("*,Auto",10,count,save).MarginOf(0,8,0,0));
        Modal("Choose files",content,650,filter);
    }
    private Control Transfers()
    {
        var list=Stack(11);
        foreach (var job in session.Jobs.Where(t => MatchDownload(t.Filename) || MatchDownload(t.Selection.DisplayName)))
        {
            var label=Txt("",12.5,Dim);
            var progress=Bar();
            var title=job.Selection.DisplayName is { Length: >0 } display ? display : job.Filename;
            var fraction=Txt("",13,Ink,SemiBold);
            var info=Stack(8,Txt(title,15,Ink,SemiBold).Hint(job.Filename),Columns("*,Auto",12,progress,fraction),label);
            void UpdateProgress()
            {
                string rate = job.Speed <= 0 ? "" : Format.Bytes(job.Speed) + "/s";
                string eta = job.Speed > 0 && job.Total > job.Received ? Format.Time((job.Total - job.Received) / (double)job.Speed) + " left" : "";
                string amount = job.Received > 0 ? Format.Bytes(job.Received) : "0 B";
                if (job.Total > 0) amount += " / " + Format.Bytes(job.Total);
                label.Text=Format.Join(job.Phase.ToString(),amount,rate,eta);
                progress.IsIndeterminate=job.Phase == Phase.Saving && job.Total <= 0;
                progress.Value=job.Progress;
                progress.Foreground=job.IsActive ? Accent : Dim;
                fraction.Text=job.Total > 0 ? $"{job.Progress:P0}" : "";
            }
            progressViews[job.Id] = UpdateProgress;
            UpdateProgress();
            if (!string.IsNullOrWhiteSpace(job.Error)) info.Children.Add(Copy(job.Error,Bad));
            var actions=Row(6);
            if (job.IsActive) actions.Children.Add(Tool("pause","Pause",() => session.Pause(job),"",16));
            else
            {
                if (job.Origin != null)
                {
                    var check = Btn("Check link",() => { },"link","ghost",Soft);
                    check.Click += async (_,_) =>
                    {
                        check.IsEnabled=false;
                        try { await session.CheckLink(job,Lifetime); Toast("Link verified. Resume to save the file."); }
                        catch (Exception ex) { Toast(UserError.Explain(ex)); }
                        finally { check.IsEnabled=true; }
                    };
                    actions.Children.Add(check);
                }
                actions.Children.Add(Btn(job.Phase == Phase.Failed ? "Retry" : "Resume",() => session.Resume(job),"play"));
            }
            actions.Children.Add(Tool("close","Cancel transfer",() => Ask("Cancel this transfer?",
                "This removes the partial copy on this PC. Completed files and TorBox downloads stay in place.","Cancel transfer",() => session.Cancel(job))));
            var cover=TransferArt(job.Selection.Film,"download",job.IsActive ? Accent : Soft,job.IsActive ? Brush("#35251F") : Raised);
            list.Children.Add(Box(Columns("Auto,*,Auto",16,cover,info.Align(HorizontalAlignment.Stretch),actions),Tile,18,14,Rim));
        }
        if (list.Children.Count == 0)
        {
            if (downloadFilter.Length > 0) list.Children.Add(Empty("search","No matches","Try another filter."));
            else list.Children.Add(Empty("pc","No transfers in progress","You’ll find completed videos in On This PC.",Btn("On This PC",() => Go(Page.Library),"pc")));
        }
        return list;
    }
}
