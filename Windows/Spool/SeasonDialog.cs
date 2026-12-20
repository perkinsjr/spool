namespace Spool;

internal sealed partial class MainWindow
{
    private void DownloadSeason(Season season)
    {
        if (session.Account == null) { SignIn(() => DownloadSeason(season)); return; }
        static string EpisodesText(int count) => count == 1 ? "1 episode" : $"{count} episodes";
        var poster = art.Picture(season.Title.Poster,6);
        poster.Width = 44; poster.Height = 66;
        var info = Columns("Auto,*",15,poster,Stack(6,Display(season.Title.Name,18,2),
            Txt(Format.Join(season.Name,EpisodesText(season.Episodes.Length)),13,Soft)).StartAt());
        var summary = Box(Layers(Backdrop(season.Title,true),info.MarginOf(12,12,12,12)),Bg,0,14,Hairline);
        summary.ClipToBounds=true;
        string? quality = null;
        var only = new CheckBox { Content="Cached only", IsChecked=true }.Named("Cached only");
        var automatic = new CheckBox { Content="Save to this PC when ready", IsChecked=State.Automatic }.Named("Save to this PC when ready");
        var hint = Txt("",13,Soft,Normal,true);
        var preview = new Border();
        var buttons = SeasonSources.Qualities.Select(value => Btn(value,() => { })).ToArray();
        foreach (var button in buttons)
        {
            button.HorizontalAlignment=HorizontalAlignment.Stretch;
            button.Height=56;
            button.Padding=new Thickness(5,7);
        }
        var choose = Stack(10,Txt("Choose video quality",14,Ink,SemiBold),Columns("*,*,*,*",9,buttons),Stack(2,only,hint));
        var options = Stack(16,choose,preview,automatic);
        var actions = new Border();
        var panel = Stack(17,summary,options,actions);
        SeasonSources? scan = null;
        bool stopping = false;
        var ct = Modal("Download season",panel,560,buttons[0]);

        void Review()
        {
            bool cachedOnly = only.IsChecked == true;
            hint.Text = cachedOnly ? "Skip episodes that aren’t cached on TorBox at this quality."
                : "Use cached sources first. TorBox may take longer to fetch the rest.";
            for (int i=0; i<buttons.Length; i++)
            {
                var label = SeasonSources.Qualities[i];
                bool selected = label == quality;
                buttons[i].Classes.Set("primary",selected);
                var content = Stack(4,Txt(label,15,selected ? Dark : Ink,Bold).Centered());
                if (scan != null)
                {
                    string suffix = cachedOnly ? "cached" : "available";
                    int count=scan.Available(label,cachedOnly);
                    content.Children.Add(Txt($"{count} {suffix}",12,selected ? Dark : count > 0 ? Good : Dim,Medium).Centered());
                    Avalonia.Automation.AutomationProperties.SetHelpText(buttons[i],$"{count} {suffix}");
                }
                else Avalonia.Automation.AutomationProperties.SetHelpText(buttons[i],"");
                buttons[i].Content = content;
            }
            var plan = quality == null ? null : scan?.Plan(quality,cachedOnly);
            if (plan != null)
            {
                int remaining = plan.Rows.Count(r => r.Status != SeasonStatus.Existing);
                var heading = remaining == 0 ? "All episodes are saved or in Downloads" : $"{plan.Count} of {remaining} available at {quality}";
                int uncached = plan.Rows.Count(r => r.Status == SeasonStatus.Uncached);
                if (uncached > 0) heading = Format.Join(heading,$"{uncached} uncached");
                var rows = Stack(0);
                foreach (var row in plan.Rows)
                {
                    var (text,color) = row.Status switch
                    {
                        SeasonStatus.Cached => ("Cached",Good),
                        SeasonStatus.Uncached => ("Uncached",Gold),
                        SeasonStatus.Existing => ("Saved or in Downloads",Dim),
                        SeasonStatus.NotCached => ("Not cached",Gold),
                        SeasonStatus.Failed => ("Lookup failed",Bad),
                        _ => ("No match",Gold)
                    };
                    var line = Columns("Auto,*,Auto",10,Txt(row.Episode.Code,12.5,Soft,Medium),
                        Txt(row.Episode.Name,12.5,Ink),Chip(text,color,color == Good ? Brush("#12372D") : Raised)).Hint(row.Release?.Name);
                    line.Height = 32;
                    rows.Children.Add(line);
                }
                var list = Scroll(rows.MarginOf(0,0,12,0));
                list.MaxHeight=145;
                preview.Child = Stack(7,Columns("*,Auto",10,Txt(heading,13,Ink,SemiBold),
                    Tool("refresh","Check again",() => _ = Scan())),Box(list,Bg,10,9));
            }
            else if (scan != null) preview.Child = scan.AlreadySaved
                ? Row(7,IconOf("check",17,Good),Txt("All episodes are saved or in Downloads",14,Good))
                : Copy("Choose a quality to review the episodes.");
            bool save = automatic.IsChecked == true;
            var labelText = (save ? "Download " : "Add ") + (plan?.Count > 0 ? EpisodesText(plan.Count) : "episodes");
            var submit = Btn(labelText,() => { if (plan != null) _ = Submit(plan,save); },save ? "download" : "cloud","primary");
            submit.IsEnabled = plan?.Count > 0;
            actions.Child = Columns("*,Auto",10,Btn("Cancel",Dismiss,style:"ghost",tint:Soft).StartAt(),submit);
        }
        void Problem(Exception ex)
        {
            scan = null;
            Review();
            preview.Child = ErrorRow(UserError.Explain(ex),() =>
            {
                if (session.Account == null) SignIn(() => DownloadSeason(season));
                else _ = Scan();
            });
        }
        async Task Scan()
        {
            scan = null;
            var status = Txt("Finding episodes…",13,Soft);
            preview.Child = Row(12,Busy(),status);
            Review();
            try
            {
                scan = await session.ScanSeason(season,ct,value => status.Text = value);
                if (!ct.IsCancellationRequested) Review();
            }
            catch (Exception ex) { if (!ct.IsCancellationRequested) Problem(ex); }
        }
        async Task Submit(SeasonPlan plan,bool save)
        {
            if (submitting || ct.IsCancellationRequested) return;
            submitting = true;
            stopping = false;
            options.IsEnabled = false;
            var status = Txt($"Added 0 of {plan.Count} episodes…",13,Soft);
            var stop = Btn("Stop",() => { stopping=true; status.Text="Finishing the current request…"; });
            actions.Child = Columns("Auto,*,Auto",12,Busy(),status,stop);
            try
            {
                var count = await session.AddSeason(plan,save,
                    n => { if (!stopping) status.Text=$"Added {n} of {plan.Count} episodes…"; },() => stopping);
                if (ct.IsCancellationRequested) return;
                submitting = false;
                Dismiss();
                toPc = false;
                downloadFilter = "";
                Go(Page.Downloads);
                Toast(count == 0 ? "These episodes are already in Downloads." : $"Added {EpisodesText(count)} to TorBox.");
            }
            catch (Exception ex) { if (!ct.IsCancellationRequested) Problem(ex); }
            finally { submitting = false; options.IsEnabled = true; }
        }
        foreach (var (button,label) in buttons.Zip(SeasonSources.Qualities))
            button.Click += (_,_) => { quality=label; Review(); };
        only.IsCheckedChanged += (_,_) => Review();
        automatic.IsCheckedChanged += (_,_) => Review();
        _ = Scan();
    }
}
