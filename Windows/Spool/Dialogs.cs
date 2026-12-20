using System.Diagnostics;

namespace Spool;

internal sealed partial class MainWindow
{
    private bool submitting;
    private CancellationToken Modal(string title, Control content, double width = 500, Control? focus = null)
    {
        dialog.Cancel();
        dialog = new();
        var ct = dialog.Token;
        var close = Tool("close","Close",Dismiss);
        var head = Columns("*,Auto",14,Display(title,23),close);
        var inner = Stack(21,head,content);
        KeyboardNavigation.SetTabNavigation(inner,KeyboardNavigationMode.Cycle);
        var card = Box(Scroll(inner),Side,24,17,Brush("#37373D"));
        card.Width=width;
        // Let the viewer adjust its scroll range while the window resizes.
        card.Margin=new Thickness(27);
        card.BoxShadow = BoxShadows.Parse("0 16 65 0 #80000000");
        var shade = new Border { Background=Brush("#BB060609") };
        shade.PointerPressed += (_,e) => { e.Handled=true; Dismiss(); };
        overlay.Child = Layers(shade,card.Centered());
        shell.IsHitTestVisible=false;
        overlay.IsVisible=true;
        Dispatcher.UIThread.Post(() => { if (!ct.IsCancellationRequested) (focus ?? close).Focus(); });
        return ct;
    }
    private void Dismiss()
    {
        if (submitting) return;
        dialog.Cancel();
        overlay.Child=null;
        overlay.IsVisible=false;
        shell.IsHitTestVisible=true;
        Focus();
    }
    private void Ask(string title,string explanation,string action,Action confirm)
    {
        var button = Btn(action,() =>
        {
            try { confirm(); Dismiss(); }
            catch (Exception ex) { Toast(UserError.Explain(ex)); }
        },style:"primary");
        Modal(title,Stack(22,Copy(explanation),Row(9,Btn("Keep",Dismiss),button).EndAt()),440);
    }

    private void SignIn(Action? after = null, bool useKey = false, bool remember = false)
    {
        if (session.Connecting) { Toast("TorBox is connecting. Try again in a moment."); return; }
        var status = new Border { IsVisible=false };
        var body = Stack(16,Copy("Use your TorBox account to send links, check the cache and save completed files on this PC."));
        var keep = new CheckBox { Content="Remember me on this PC", IsChecked=remember, Foreground=Soft }.Named("Remember me on this PC");
        var notice = Copy("",Dim);
        void ExplainStorage() => notice.Text = keep.IsChecked == true
            ? "Windows encrypts your key for your Windows account. Disconnect in Settings to remove it."
            : session.Remembered ? "Signing in for this session removes your saved login. You’ll sign in again after quitting Spool."
            : "Session only. Spool forgets your key when you quit.";
        keep.IsCheckedChanged += (_,_) => ExplainStorage();
        ExplainStorage();
        CancellationToken ct = default;
        void Error(Exception ex)
        {
            if (ct.IsCancellationRequested) return;
            status.Child=Copy(UserError.Explain(ex),Bad);
            status.IsVisible=true;
        }
        async Task Complete(string key)
        {
            keep.IsEnabled=false;
            try { await session.Connect(key,ct,keep.IsChecked == true); }
            finally { keep.IsEnabled=true; }
            if (ct.IsCancellationRequested) return;
            Dismiss();
            Toast("TorBox connected.");
            if (route.Page == Page.Detail && route.Film != null) Lookup(route.Film);
            after?.Invoke();
        }
        if (useKey)
        {
            var input = new TextBox { Watermark="TorBox API key", PasswordChar='●', MaxLength=4096, IsUndoEnabled=false }.Named("TorBox API key");
            var connect = Btn("Connect account",() => { },style:"primary");
            async Task Submit()
            {
                if (!connect.IsEnabled) return;
                string token = input.Text?.Trim() ?? "";
                if (token.Length == 0) { Error(new UserError("Paste your key first.")); return; }
                input.Text="";
                connect.IsEnabled = false;
                try { await Complete(token); }
                catch (Exception ex) { Error(ex); }
                finally { connect.IsEnabled=true; }
            }
            connect.Click += async (_,_) => await Submit();
            input.KeyDown += async (_,e) => { if (e.Key == Key.Enter) { e.Handled=true; await Submit(); } };
            body.Children.Add(Stack(7,Txt("API key",13,Ink,SemiBold),input));
            body.Children.Add(status);
            body.Children.Add(Columns("*,Auto",8,Btn("Use browser sign-in",() => SignIn(after,false,keep.IsChecked == true),style:"ghost",tint:Accent).StartAt(),connect));
            ct=Modal("Connect TorBox",body,500,input);
            ct.Register(() => input.Text="");
        }
        else
        {
            var start=Btn("Sign in with TorBox",() => { },"open","primary",size:14);
            start.HorizontalAlignment=HorizontalAlignment.Stretch;
            start.Height=44;
            var panel = new Border { Child=start };
            body.Children.Add(panel);
            body.Children.Add(status);
            body.Children.Add(Btn("Use an API key instead",() => SignIn(after,true,keep.IsChecked == true),style:"ghost",tint:Accent).Centered());
            ct=Modal("Connect TorBox",body,500,start);
            start.Click += async (_,_) =>
            {
                panel.Child=Busy().Centered();
                status.IsVisible=false;
                try
                {
                    var grant=await session.Box.Start(ct);
                    if (ct.IsCancellationRequested) return;
                    void Open()
                    {
                        try { Process.Start(new ProcessStartInfo(grant.VerificationUrl.AbsoluteUri) { UseShellExecute=true }); }
                        catch { Error(new UserError("Couldn’t open your browser. Use your API key to connect.")); }
                    }
                    var code=Txt(grant.Code,30,Ink,Bold);
                    code.LetterSpacing=6;
                    panel.Child=Stack(15,Copy("Confirm this code in your browser, then return to Spool."),
                        Box(code.Centered(),Raised,17,10),Row(12,Busy(),Txt("Waiting for approval",13,Dim)).Centered(),
                        Btn("Open TorBox again",Open,"open").Centered());
                    Open();
                    while (true)
                    {
                        await Task.Delay(TimeSpan.FromSeconds(grant.Interval),ct);
                        string? key=await session.Box.Redeem(grant,ct);
                        if (key == null) continue;
                        await Complete(key);
                        return;
                    }
                }
                catch (Exception ex) { if (!ct.IsCancellationRequested) { panel.Child=start; Error(ex); } }
            };
        }
        body.Children.Insert(1,Stack(4,keep,notice));
    }

    private void AddLink(string value = "")
    {
        var text=new TextBox { Text=value,Watermark="Paste a magnet, info hash or file URL", TextWrapping=TextWrapping.Wrap,
            AcceptsReturn=false,MinHeight=76,MaxHeight=144,MaxLength=32768,VerticalContentAlignment=VerticalAlignment.Top }.Named("Download address");
        var message=Copy("",Bad);
        message.IsVisible=false;
        void Next()
        {
            try
            {
                var input=Source.Parse(text.Text ?? "");
                string label=input.PublicVideo ? Media.Clean(new Uri(input.Value).LocalPath) : input.Label;
                text.Text="";
                if (!session.IsTitleSearch(search.Text ?? "")) search.Text="";
                Confirm(new(input,label,input.Description),new());
            }
            catch (Exception ex) { message.Text=UserError.Explain(ex); message.IsVisible=true; }
        }
        text.KeyDown += (_,e) => { if (e.Key == Key.Enter) { e.Handled=true; Next(); } };
        Modal("Add a download",Stack(15,Copy("Send a magnet, torrent or direct file link to TorBox."),text,message,
            Columns("*,Auto",12,Btn("Choose a .torrent file",() => _ = PickFiles(true),"folder","ghost",Soft).StartAt(),
                Btn("Continue",Next,"next","primary"))),540,text);
    }

    private void Confirm(Release release, Selection selection)
    {
        var source=release.Input;
        string info=Format.Join(source.Label,source.Description,release.Quality,release.Bytes > 0 ? Format.Bytes(release.Bytes) : release.Size);
        var summary=Stack(8,Txt(release.Name,15,Ink,SemiBold,true,3),Txt(info,12.5,Dim,Normal,true,3));
        if (selection.Film != null) summary.Children.Insert(0,Txt(selection.DisplayName,13,Accent,Medium,true,2));
        var auto=new CheckBox { Content="Save to this PC when ready", IsChecked=State.Automatic };
        var status=Copy("",Bad); status.IsVisible=false;
        var details=Stack(17,Box(summary,Raised,16,10),auto);
        var add=Btn(session.Account == null ? "Connect TorBox" : "Add to TorBox",() => { },"cloud","primary");
        var actions=Row(9);
        if (source.PublicVideo)
        {
            actions.Children.Add(Btn("Save directly to PC",() =>
            {
                try
                {
                    session.SavePublic(release,selection);
                    Dismiss();
                    ShowTransfers();
                }
                catch (Exception ex) { status.Text=UserError.Explain(ex); status.IsVisible=true; }
            },"download",session.Account == null ? "primary" : ""));
            if (session.Account == null) add=Btn("Connect TorBox",() => { },"cloud");
        }
        actions.Children.Add(add);
        add.Click += async (_,_) =>
        {
            if (session.Account == null) { SignIn(() => Confirm(release,selection)); return; }
            if (submitting) return;
            submitting=true;
            actions.IsEnabled=false;
            status.IsVisible=false;
            add.Content=Txt("Adding…",13,Dark,SemiBold);
            try
            {
                await session.Add(release,selection,auto.IsChecked == true);
                submitting=false;
                Dismiss();
                toPc=false;
                downloadFilter="";
                Go(Page.Downloads);
                Toast("Added to TorBox.");
            }
            catch (Exception ex)
            {
                status.Text=UserError.Explain(ex);
                status.IsVisible=true;
                add.Content=Txt("Try again",13,Dark,SemiBold);
            }
            finally { submitting=false; actions.IsEnabled=true; }
        };
        if (source.PublicVideo && session.Account == null) auto.IsVisible=false;
        if (source.PublicVideo) details.Children.Add(Copy("Save directly to skip TorBox for this public video.",Dim));
        details.Children.Add(status);
        details.Children.Add(actions.EndAt());
        Modal("Review download",details,535);
    }
}
