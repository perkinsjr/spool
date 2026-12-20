using Avalonia.Interactivity;
using Avalonia.VisualTree;
using LibVLCSharp.Avalonia;
using LibVLCSharp.Shared;
using System.Runtime.InteropServices;
using VlcMedia = LibVLCSharp.Shared.Media;

namespace Spool;

internal sealed partial class MainWindow
{
    private Playback? playback;
    private Task? stopping;
    private WindowState previousState;
    private Movie? pendingNext;

    private void PlayQueue(IEnumerable<Movie> movies, bool restart = false)
    {
        if (playerHost.IsVisible || closing) return;
        var playlist=movies.ToArray();
        var first=State.StartQueue(playlist);
        if (first == null) { Toast("Spool can’t find these videos. Reconnect the drive or add the files again."); return; }
        session.Save(false);
        Play(first,restart || first != playlist[0],queued:true);
    }

    private void Play(Movie movie, bool restart = false, bool queued = false, bool muted = false, float speed = 1)
    {
        if (playerHost.IsVisible || closing) return;
        if (!File.Exists(movie.Path) || !Media.Video(movie.Path))
        {
            Toast("This video is missing. Reconnect the drive or open the file from its new location.");
            return;
        }
        try
        {
            playback = new Playback(this,movie,restart,queued,muted,speed);
            shell.IsVisible=false;
            playerHost.IsVisible=true;
            playerHost.Child=playback.Surface;
            Title=movie.PlaybackTitle + " — Spool";
            playback.Start();
        }
        catch
        {
            Toast("Spool couldn’t start its player. Extract all the Windows app files together or reinstall Spool.");
            _ = StopPlayback();
        }
    }
    private void FullScreen()
    {
        if (WindowState == WindowState.FullScreen) WindowState=previousState;
        else { previousState=WindowState; WindowState=WindowState.FullScreen; }
        playback?.ShowControls();
    }
    private void PlayerKey(KeyEventArgs e)
    {
        if (playback == null) return;
        playback.ShowControls();
        switch (e.Key)
        {
            case Key.Escape: if (WindowState == WindowState.FullScreen) FullScreen(); else _ = StopPlayback(); break;
            case Key.F: FullScreen(); break;
            case Key.Space: playback.Toggle(); break;
            case Key.M: playback.Mute(); break;
            case Key.Left: playback.SeekRelative(-10); break;
            case Key.Right: playback.SeekRelative(10); break;
            case Key.Up: playback.AdjustVolume(5); break;
            case Key.Down: playback.AdjustVolume(-5); break;
            default: return;
        }
        e.Handled = true;
    }
    private Task StopPlayback(Movie? next = null)
    {
        // A close or a new file arriving during the handoff cancels the pending start.
        pendingNext=next;
        if (stopping is { IsCompleted:false }) return stopping;
        return stopping=Stop();
        async Task Stop()
        {
            var old=playback;
            playback=null;
            if (old != null) await old.Close();
            playerHost.Child=null;
            playerHost.IsVisible=false;
            if (!closing && pendingNext is {} following && old != null && File.Exists(following.Path))
            {
                pendingNext=null;
                stopping=null;
                Play(following,restart:true,queued:true,muted:old.Muted,speed:old.Speed);
                return;
            }
            if (WindowState == WindowState.FullScreen) FullScreen();
            shell.IsVisible=true;
            Title="Spool";
            if (!closing) { Focus(); Redraw(); }
        }
    }

    private sealed class Playback
    {
        private readonly MainWindow window;
        private readonly Movie movie;
        private readonly VideoView video;
        private readonly Button pause, sound, full, tracks, rate, upNext, next;
        public bool Muted => muted;
        public float Speed => speed;
        private bool queued;
        private readonly Slider seek, volume;
        private readonly TextBlock elapsed = Txt("0:00",12.5,Soft), duration = Txt("0:00",12.5,Soft), status = Txt("Opening…",13,Dim);
        private readonly DispatcherTimer timer = new() { Interval=TimeSpan.FromMilliseconds(220) };
        private readonly Control header, transport;
        private readonly CancellationTokenSource stopped = new();
        private LibVLC? vlc;
        private MediaPlayer? player;
        private Task? initializing;
        private long lastSave, lastInteraction;
        private long resumeAt;
        private bool dragging, ended, updating, muted, paused, failed, controlsVisible = true;
        private float speed = 1;
        public Control Surface { get; }

        public Playback(MainWindow window,Movie movie,bool restart,bool queued,bool muted,float speed)
        {
            this.window=window;
            this.movie=movie;
            this.queued=queued;
            this.muted=muted;
            this.speed=speed;
            resumeAt = !restart && movie.Resume ? (long)(movie.Position*1000) : 0;
            var back = Tool("left","Back to library",() => _ = window.StopPlayback(),"ghost",21);
            upNext=Btn($"Up next ({Math.Max(0,window.State.PlayQueue.Count-1)})",ShowQueue,style:"glass");
            next=Tool("next","Next video",() => Advance());
            upNext.IsVisible=queued;
            next.IsVisible=queued && window.State.PlayQueue.Count > 1;
            var identity = LocalLibrary.Identify(movie);
            var title = Stack(3,Display(identity?.Show ?? movie.PlaybackTitle,18));
            if (identity is {} episode) title.Children.Add(Txt(episode.Episode.ToString(),13,Soft,Medium));
            header = Columns("Auto,*,Auto",14,back,title.Hint(movie.Path),
                Row(8,status,upNext,next)).MarginOf(18,12,24,12);
            var taps = new Border { Background=Brush("#01000000") };
            taps.DoubleTapped += (_,_) => window.FullScreen();
            taps.PointerMoved += (_,_) => ShowControls();
            video = new VideoView { Content=taps,Focusable=false };
            video.DoubleTapped += (_,_) => window.FullScreen();
            pause = Tool("pause","Play or pause  (Space)",Toggle,"selected",21,Bg);
            pause.Height=pause.Width=50;
            pause.Padding=new Thickness(0);
            pause.CornerRadius=new CornerRadius(25);
            sound = Tool(muted ? "mute" : "volume","Mute or unmute  (M)",Mute);
            volume=new Slider { Minimum=0,Maximum=100,Value=Math.Clamp(window.State.Volume,0,100),Width=95,IsSnapToTickEnabled=true,TickFrequency=1 };
            volume.Named("Volume");
            volume.ValueChanged += (_,_) =>
            {
                if (player == null) return;
                window.State.Volume = (int)volume.Value;
                player.Volume=(int)volume.Value;
                if (muted) Mute();
            };
            seek=new Slider { Minimum=0,Maximum=1,Value=0,IsEnabled=false,SmallChange=1,LargeChange=10 };
            seek.Named("Playback position");
            var preview=Txt("",13,Ink,SemiBold);
            ToolTip.SetTip(seek,preview);
            ToolTip.SetShowDelay(seek,150);
            Track? track=null;
            seek.TemplateApplied += (_,_) => track=null;
            seek.PointerMoved += (_,e) =>
            {
                track ??= seek.GetVisualDescendants().OfType<Track>().FirstOrDefault();
                if (track == null || !seek.IsEnabled) return;
                double knob=track.Thumb?.Bounds.Width ?? 0;
                double position=(e.GetPosition(track).X-knob/2)/Math.Max(1,track.Bounds.Width-knob);
                preview.Text=Format.Time(seek.Maximum*Math.Clamp(position,0,1));
            };
            seek.AddHandler(PointerPressedEvent, (_,_) => dragging=true, RoutingStrategies.Tunnel);
            seek.AddHandler(PointerReleasedEvent, (_,_) => dragging=false, RoutingStrategies.Tunnel);
            seek.PointerCaptureLost += (_,_) => dragging=false;
            seek.ValueChanged += (_,_) =>
            {
                if (!updating && player is { IsSeekable:true })
                {
                    player.Time=(long)(seek.Value*1000);
                    elapsed.Text=Format.Time(seek.Value);
                }
            };
            full=Tool("full","Toggle full screen  (F)",window.FullScreen,"ghost",21);
            tracks=Tool("tracks","Audio and subtitles",Tracks,"ghost",21);
            rate=Btn($"{speed:0.##}×",Rates,style:"glass");
            rate.Padding=new Thickness(8,6);
            rate.CornerRadius=new CornerRadius(18);
            rate.Width=65;
            var middle=Row(13,Tool("rewind","Back 10 seconds",() => SeekRelative(-10),"ghost",20),pause,
                Tool("forward","Forward 10 seconds",() => SeekRelative(10),"ghost",20));
            var timeline=Columns("Auto,*,Auto",14,elapsed,seek,duration);
            transport=Stack(0,timeline,Columns("*,Auto,*",8,Row(5,sound,volume),middle,Row(8,rate,tracks,full).EndAt())).MarginOf(25,3,25,19);
            Surface=Box(Rows("Auto,*,Auto",0,header,video,transport),Brush("#060607"));
            Surface.PointerMoved += (_,_) => ShowControls();
            timer.Tick += (_,_) => Tick();
            ShowControls();
        }
        public void Start()
        {
            pause.Focus();
            initializing=Open();
        }
        private LibVLC CreateEngine()
        {
            var arch = RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "win-arm64" : "win-x64";
            LibVLCSharp.Shared.Core.Initialize(Path.Combine(AppContext.BaseDirectory,"libvlc",arch));
            var args=new List<string> { "--quiet","--no-video-title-show","--no-snapshot-preview","--no-metadata-network-access" };
            // The window test suite must never open an audio device, even while the stream is starting.
            if (window.silent) args.AddRange(["--no-audio","--aout=dummy"]);
            if (window.State.SoftwareVideo || Program.CompatibilityRuntime) args.AddRange(["--vout=wingdi","--avcodec-hw=none"]);
            return new LibVLC(args.ToArray());
        }
        private async Task Open()
        {
            try
            {
                vlc=await Task.Run(CreateEngine);
                if (stopped.IsCancellationRequested) return;
                player=new MediaPlayer(vlc) { EnableKeyInput=false,EnableMouseInput=false,EnableHardwareDecoding=!(window.State.SoftwareVideo || Program.CompatibilityRuntime) };
                video.MediaPlayer=player;
                player.EncounteredError += (_,_) => Dispatcher.UIThread.Post(Error);
                player.EndReached += (_,_) => Dispatcher.UIThread.Post(Finish);
                player.Playing += (_,_) => Dispatcher.UIThread.Post(Playing);
                using var media = new VlcMedia(vlc,movie.Path,FromType.FromPath);
                if (window.silent) media.AddOption(":no-audio");
                player.Mute=muted;
                player.Volume=muted ? 0 : (int)volume.Value;
                if (!player.Play(media)) { Error(); return; }
                timer.Start();
            }
            catch { Error(); }
        }
        private void Playing()
        {
            if (stopped.IsCancellationRequested || player == null) return;
            player.Mute=muted;
            player.Volume=(int)volume.Value;
            if (speed != 1) player.SetRate(speed);
            ended = failed = false;
            if (resumeAt > 0 && player.IsSeekable) { player.Time=resumeAt; resumeAt=0; }
            movie.Played=DateTimeOffset.UtcNow;
            movie.Finished=false;
            lastSave = Environment.TickCount64;
            status.Text="";
            ShowControls();
        }
        private void Error()
        {
            if (stopped.IsCancellationRequested) return;
            failed=true;
            status.Text="Playback failed";
            ShowControls();
            window.Toast("Couldn’t play this file. Check that the video is complete and all Spool files are installed.");
        }
        private void Finish()
        {
            if (stopped.IsCancellationRequested || ended || failed) return;
            ended=movie.Finished=true;
            movie.Position=0;
            SetPaused(true);
            status.Text="Watched";
            if (queued) Advance();
            else window.session.Save(false);
            ShowControls();
        }
        private void Advance(Movie? target = null)
        {
            if (!queued || stopped.IsCancellationRequested || window.playback != this ||
                window.State.PlayQueue.FirstOrDefault() != movie.Id) return;
            bool more=window.State.PlayQueue.Count > 1;
            var following=window.State.AdvanceQueue(movie,target);
            window.session.Save(false);
            if (following != null) _ = window.StopPlayback(following);
            else if (window.State.PlayQueue.Count == 0)
            {
                queued=upNext.IsVisible=next.IsVisible=false;
                if (more) window.Toast("The remaining videos are missing. Reconnect the drive or add the files again.");
            }
        }
        private void ShowQueue()
        {
            var menu=new ContextMenu();
            foreach (var item in window.State.QueuedMovies().Skip(1))
                menu.Items.Add(Choice(item.PlaybackTitle,false,() => Advance(item)));
            if (menu.Items.Count > 0) menu.Items.Add(new Separator());
            menu.Items.Add(Choice("Clear queue",false,() =>
            {
                if (stopped.IsCancellationRequested) return;
                queued=upNext.IsVisible=next.IsVisible=false;
                window.State.PlayQueue.Clear();
                window.session.Save(false);
            }));
            upNext.ContextMenu=menu;
            menu.Open(upNext);
        }
        private void SetPaused(bool value)
        {
            if (paused == value) return;
            paused=value;
            pause.Content=IconOf(value ? "play" : "pause",21,Bg);
        }
        public void ShowControls()
        {
            lastInteraction=Environment.TickCount64;
            bool fullscreen=window.WindowState == WindowState.FullScreen;
            if (!controlsVisible) { controlsVisible = true; header.IsVisible=transport.IsVisible=true; }
            if (full.Tag as bool? != fullscreen)
            {
                full.Tag=fullscreen;
                full.Content=IconOf(fullscreen ? "exitfull" : "full",21);
            }
        }
        private void Tick()
        {
            if (player == null || stopped.IsCancellationRequested || ended || failed) return;
            var length=player.Length;
            var time=player.Time;
            bool ready=player.State is VLCState.Playing or VLCState.Paused;
            if (resumeAt > 0 && ready && player.IsSeekable && length > 0)
            {
                player.Time=Math.Min(resumeAt,length-1);
                resumeAt=0;
                return;
            }
            if (!ready || time < 0) return;
            SetPaused(player.State == VLCState.Paused);
            status.Text=paused ? "Paused" : "";
            if (length > 0)
            {
                movie.Duration=length/1000d;
                duration.Text=Format.Time(movie.Duration);
            }
            if (!dragging)
            {
                updating=true;
                seek.Maximum=Math.Max(1,movie.Duration);
                seek.Value=movie.Position=time/1000d;
                elapsed.Text=Format.Time(movie.Position);
                updating=false;
            }
            seek.IsEnabled=player.IsSeekable && length > 0;
            long now=Environment.TickCount64;
            if (now - lastSave > 5000) { lastSave=now; window.session.Save(false); }
            if (window.WindowState == WindowState.FullScreen && !paused && controlsVisible && !dragging &&
                now - lastInteraction > 3200 && tracks.ContextMenu?.IsOpen != true && rate.ContextMenu?.IsOpen != true && upNext.ContextMenu?.IsOpen != true)
            {
                controlsVisible=false;
                header.IsVisible=transport.IsVisible=false;
            }
        }
        public void Toggle()
        {
            if (player == null) return;
            if (ended || failed)
            {
                movie.Position=0;
                ended=failed=false;
                player.Stop();
                player.Play();
            }
            else player.SetPause(player.IsPlaying);
            ShowControls();
        }
        public void SeekRelative(int seconds)
        {
            if (player is { IsSeekable:true }) player.Time=Math.Clamp(player.Time+seconds*1000L,0,Math.Max(0,player.Length-1));
        }
        public void AdjustVolume(int change) => volume.Value=Math.Clamp(volume.Value+change,0,100);
        public void Mute()
        {
            muted=!muted;
            if (player != null) player.Mute=muted;
            sound.Content=IconOf(muted ? "mute" : "volume");
        }
        private static MenuItem Choice(string name, bool selected, Action choose)
        {
            var item=new MenuItem { Header=string.IsNullOrEmpty(name) ? "Track" : name };
            if (selected) item.Icon=IconOf("check",15,Accent);
            item.Click += (_,_) => choose();
            return item;
        }
        private void Rates()
        {
            var menu=new ContextMenu();
            foreach (float value in new[] { .5f,.75f,1f,1.25f,1.5f,1.75f,2f })
                menu.Items.Add(Choice($"{value:0.##}×",speed == value,() =>
                {
                    if (player?.SetRate(value) == 0) { speed=value; rate.Content=Txt($"{speed:0.##}×",13,Ink,SemiBold); }
                }));
            rate.ContextMenu=menu;
            menu.Open(rate);
        }
        private void Tracks()
        {
            if (player == null) return;
            var menu=new ContextMenu();
            void Label(string name) => menu.Items.Add(new MenuItem { Header=Eyebrow(name), IsEnabled=false });
            Label("Audio");
            foreach (var track in player.AudioTrackDescription ?? [])
                menu.Items.Add(Choice(track.Name,track.Id == player.AudioTrack,() => player.SetAudioTrack(track.Id)));
            menu.Items.Add(new Separator());
            Label("Subtitles");
            menu.Items.Add(Choice("Off",player.Spu == -1,() => player.SetSpu(-1)));
            foreach (var track in (player.SpuDescription ?? []).Where(t => t.Id >= 0))
                menu.Items.Add(Choice(track.Name,track.Id == player.Spu,() => player.SetSpu(track.Id)));
            menu.Items.Add(Choice("Load subtitle file…",false,() => _ = LoadSubtitles()));
            tracks.ContextMenu=menu;
            menu.Open(tracks);
        }
        private async Task LoadSubtitles()
        {
            try
            {
                var picked=await window.StorageProvider.OpenFilePickerAsync(new()
                { Title="Load subtitles",FileTypeFilter=[FileType("Subtitles",Media.Subtitles)] });
                if (picked.FirstOrDefault()?.TryGetLocalPath() is {} path && Media.Subtitle(path) && !stopped.IsCancellationRequested)
                {
                    if (player?.AddSlave(MediaSlaveType.Subtitle,new Uri(path).AbsoluteUri,true) != true)
                        window.Toast("Couldn’t load this subtitle file.");
                }
            }
            catch (Exception ex) { window.Toast(UserError.Explain(ex)); }
        }
        public async Task Close()
        {
            if (stopped.IsCancellationRequested) return;
            stopped.Cancel();
            timer.Stop();
            window.session.Save(false);
            if (initializing != null) await initializing;
            if (player != null)
            {
                await Task.Run(player.Stop);
                video.MediaPlayer=null;
                player.Dispose();
                player=null;
            }
            vlc?.Dispose();
        }
    }
}
