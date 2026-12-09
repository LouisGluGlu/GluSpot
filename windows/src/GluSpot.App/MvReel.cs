using GluSpot.Core.Colors;
using GluSpot.Core.Library;
using GluSpot.Core.Lyrics;
using GluSpot.Core.Net;
using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Brushes;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using global::Windows.Media.Core;
using global::Windows.Media.Playback;

namespace GluSpot.App;

/// <summary>The artist's own videos playing silently behind the header, five seconds of each from its chorus, round and
/// round (MacMvReel, phone MvReel). When one of their songs plays, its video comes next: six clips spread over it. Drawn
/// frame by frame (the video's own surface cannot be masked), fading toward the bottom as the still under it does; nothing
/// playing leaves the still.</summary>
public sealed partial class MvReel : Grid
{
    private sealed class Screen
    {
        public readonly MediaPlayer Player = new() { IsMuted = true, AutoPlay = false, IsVideoFrameServerEnabled = true };
        public CanvasRenderTarget? Frame;
        public bool HasFrame;
        public double Until;
        public double Alpha, From, To;
        public DateTime FadeAt;
        public double FadeMs = 250;
        public int Order;

        public Screen()
        {
            // A silent picture, not something the system's media keys and flyout should know of.
            Player.CommandManager.IsEnabled = false;
            Player.AudioCategory = MediaPlayerAudioCategory.Movie;
        }

        public void Fade(double to, double ms)
        {
            From = Alpha;
            To = to;
            FadeMs = ms;
            FadeAt = DateTime.Now;
        }

        /// <summary>The opacity now, on an ease-out.</summary>
        public bool Step()
        {
            var t = Math.Clamp((DateTime.Now - FadeAt).TotalMilliseconds / FadeMs, 0, 1);
            Alpha = From + (To - From) * (1 - Math.Pow(1 - t, 3));
            return t < 1;
        }
    }

    private readonly Screen[] _screens = [new(), new()];
    private readonly CanvasControl _canvas = new() { IsHitTestVisible = false };
    private int _front;
    private readonly IReadOnlyList<Mv> _mvs;
    private readonly Func<IReadOnlyList<Song>> _songs;
    private readonly List<(Mv Mv, int Start)> _featured = [];
    private readonly CancellationTokenSource _stop = new();
    private string? _ownId;
    private bool _running;
    private int _queued;
    private bool _told, _covering;

    /// <summary>The video now showing (its still colours the page on the Mac).</summary>
    public event Action<Mv>? Playing;

    /// <summary>A video now covers the whole header: what is under it can go.</summary>
    public event Action? Covering;

    /// <summary>Nothing more will play (none of the videos would): the still should come back.</summary>
    public event Action? Ended;

    /// <summary>While the player page or a video is open, the reel waits.</summary>
    public Func<bool> Held { get; set; } = () => false;

    /// <summary>Opacity down the header, as (place 0–1, opacity): the mask the still under it has.</summary>
    public IReadOnlyList<(float At, double Keep)> Mask { get; set; } = new[] { (0f, 1.0), (1f, 1.0) };

    public MvReel(IReadOnlyList<Mv> mvs, Func<IReadOnlyList<Song>> songs)
    {
        _mvs = mvs;
        _songs = songs;
        IsHitTestVisible = false;
        Children.Add(_canvas);
        _canvas.Draw += Draw;
        foreach (var s in _screens)
            s.Player.VideoFrameAvailable += (_, _) =>
            {
                // Coalesce: one redraw waiting at a time.
                if (Interlocked.Exchange(ref _queued, 1) == 0) DispatcherQueue.TryEnqueue(() => { _queued = 0; _canvas.Invalidate(); });
            };
        Loaded += (_, _) => Start();
        Unloaded += (_, _) => Stop();
    }

    private void Draw(CanvasControl sender, CanvasDrawEventArgs args)
    {
        var w = (float)sender.ActualWidth;
        var h = (float)sender.ActualHeight;
        if (w <= 0 || h <= 0) return;
        var ds = args.DrawingSession;
        var moving = false;
        var stops = Mask.Select(m => new CanvasGradientStop { Position = m.At, Color = global::Windows.UI.Color.FromArgb((byte)Math.Round(m.Keep * 255), 255, 255, 255) }).ToArray();
        using var mask = new CanvasLinearGradientBrush(sender, stops) { StartPoint = new Vector2(0, 0), EndPoint = new Vector2(0, h) };
        using (ds.CreateLayer(mask))
        {
            foreach (var s in _screens.OrderBy(x => x.Order))
            {
                moving |= s.Step();
                if (s.Alpha <= 0.001) continue;
                var session = s.Player.PlaybackSession;
                var vw = (int)session.NaturalVideoWidth;
                var vh = (int)session.NaturalVideoHeight;
                if (vw <= 0 || vh <= 0) continue;
                if (s.Frame is null || (int)s.Frame.SizeInPixels.Width != vw || (int)s.Frame.SizeInPixels.Height != vh)
                {
                    s.Frame?.Dispose();
                    s.Frame = new CanvasRenderTarget(sender.Device, vw, vh, 96);
                    s.HasFrame = false;
                }
                // No new frame (a stall): the last one stays.
                try
                {
                    s.Player.CopyFrameToVideoSurface(s.Frame);
                    s.HasFrame = true;
                }
                catch (Exception e)
                {
                    if (!_told) { _told = true; CrashLog.Write("mv reel frame", e); }
                }
                if (!s.HasFrame) continue;
                if (s.Alpha >= 0.99 && !_covering)
                {
                    _covering = true;
                    DispatcherQueue.TryEnqueue(() => Covering?.Invoke());
                }

                // 16:9 filling the header, a little larger to lose letterbox bars.
                var scale = Math.Max(w / vw, h / vh) * 1.18f;
                var dw = vw * scale;
                var dh = vh * scale;
                ds.DrawImage(s.Frame, new global::Windows.Foundation.Rect((w - dw) / 2, (h - dh) / 2, dw, dh),
                    new global::Windows.Foundation.Rect(0, 0, vw, vh), (float)s.Alpha);
            }
        }
        if (moving) DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => _canvas.Invalidate());
    }

    /// <summary>The playing song's own video, if it is one of theirs: six clips spread over it come next.</summary>
    public void Feature(Mv? mv)
    {
        if (mv?.Id == _ownId) return;
        _ownId = mv?.Id;
        _featured.Clear();
        if (mv is null) return;
        var from = (int)(mv.DurationMs * 0.04);
        var bin = ((int)(mv.DurationMs * 0.96) - from) / 6;
        if (bin < 5000) _featured.Add((mv, 0));
        else for (var i = 0; i < 6; i++) _featured.Add((mv, from + bin * i + Random.Shared.Next(0, bin - 5000)));
    }

    public void Stop()
    {
        _stop.Cancel();
        foreach (var s in _screens)
        {
            s.Player.Pause();
            s.Player.Source = null;
        }
        _canvas.RemoveFromVisualTree();
    }

    private async void Start()
    {
        if (_running || _stop.IsCancellationRequested) return;
        _running = true;
        var ct = _stop.Token;
        // The newest 20 five times as likely to come early.
        var order = _mvs.Select((m, i) => (m, i)).Where(x => MvMatch.Own(x.m))
            .Select(x => (x.m, k: Math.Pow(Random.Shared.NextDouble(), x.i < 20 ? 0.2 : 1))).OrderByDescending(x => x.k).Select(x => x.m).ToList();
        var known = new Dictionary<string, int>();
        int next = 0, dead = 0;
        try
        {
            while (!ct.IsCancellationRequested)
            {
                (Mv Mv, int Start) clip;
                if (_featured.Count > 0) { clip = _featured[0]; _featured.RemoveAt(0); }
                else
                {
                    if (order.Count == 0) return;
                    var mv = order[next++ % order.Count];
                    if (!known.TryGetValue(mv.Id, out var at)) known[mv.Id] = at = mv.DurationMs > 12_000 ? await Highlight(mv, ct) : 0;
                    clip = (mv, at);
                }
                var ok = await Show(clip.Mv, clip.Start, ct);
                dead = ok ? 0 : dead + 1;
                // Nothing plays: the still picture stays.
                if (dead > Math.Max(3, order.Count))
                {
                    foreach (var s in _screens) s.Fade(0, 600);
                    _canvas.Invalidate();
                    Ended?.Invoke();
                    return;
                }
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { CrashLog.Write("mv reel", e); }
    }

    /// <summary>Where the video's song has its chorus (NetEase's mark, else the lyrics' repeated section).</summary>
    private async Task<int> Highlight(Mv mv, CancellationToken ct)
    {
        if (MvMatch.Song(mv, _songs()) is not { } song) return MvMatch.Start(mv, 0, null);
        try
        {
            var mark = App.Netease.ChorusStartMsAsync(song.Id, ct);
            var sheet = LyricSheet.Parse(await App.Netease.LyricsAsync(song.Id, ct));
            var section = SeaClimax.LyricSection(sheet.Lines.Select(l => new SeaClimax.Line(l.StartMs, l.Text)), song.DurationMs);
            return MvMatch.Start(mv, song.DurationMs, SeaClimax.Choose(await mark, section, song.DurationMs));
        }
        catch (Exception e) when (e is NcmException or HttpRequestException) { return MvMatch.Start(mv, song.DurationMs, null); }
    }

    /// <summary>Readies one clip on the hidden screen, lets the shown one finish, then swaps.</summary>
    private async Task<bool> Show(Mv mv, int start, CancellationToken ct)
    {
        if (await App.Netease.MvUrlAsync(mv.Id, ct) is not { } url || ct.IsCancellationRequested) return false;
        var back = _screens[1 - _front];
        var opened = new TaskCompletionSource<bool>();
        void Opened(MediaPlayer p, object o) => opened.TrySetResult(true);
        void Failed(MediaPlayer p, MediaPlayerFailedEventArgs e) => opened.TrySetResult(false);
        back.Player.MediaOpened += Opened;
        back.Player.MediaFailed += Failed;
        try
        {
            back.HasFrame = false;
        back.Player.Source = MediaSource.CreateFromUri(new Uri(url));
            if (await Task.WhenAny(opened.Task, Task.Delay(15_000, ct)) != opened.Task || !opened.Task.Result) return false;
        }
        finally
        {
            back.Player.MediaOpened -= Opened;
            back.Player.MediaFailed -= Failed;
        }
        var session = back.Player.PlaybackSession;
        // Portrait videos never play in the landscape header.
        if (session.NaturalVideoHeight > session.NaturalVideoWidth) return false;
        var sought = new TaskCompletionSource();
        void Sought(MediaPlaybackSession s, object o) => sought.TrySetResult();
        session.SeekCompleted += Sought;
        session.Position = TimeSpan.FromMilliseconds(start);
        await Task.WhenAny(sought.Task, Task.Delay(8000, ct));
        session.SeekCompleted -= Sought;
        var shown = _screens[_front];
        var first = shown.Alpha <= 0.001;
        if (!first)
        {
            while (!ct.IsCancellationRequested && shown.Until > 0)
            {
                var s = shown.Player.PlaybackSession;
                var t = s.Position.TotalMilliseconds;
                if (t >= shown.Until || s.PlaybackState is MediaPlaybackState.None || t >= s.NaturalDuration.TotalMilliseconds - 120) break;
                await Task.Delay(60, ct);
            }
        }
        while (Held() && !ct.IsCancellationRequested)
        {
            shown.Player.Pause();
            await Task.Delay(300, ct);
        }
        ct.ThrowIfCancellationRequested();
        back.Until = session.Position.TotalMilliseconds + 5000;
        back.Player.Play();
        Playing?.Invoke(mv);
        back.Order = shown.Order + 1;
        back.Fade(1, first ? 900 : 250);
        _front = 1 - _front;
        _canvas.Invalidate();
        await Task.Delay(first ? 900 : 300, ct);
        shown.Fade(0, 1);
        shown.Player.Pause();
        return true;
    }
}

/// <summary>An MV over the whole window, with its sound; the music steps aside and comes back after (MacMvViewer). Drawn
/// frame by frame like the reel, under a glass card with play / pause, the seek bar and the time. Space plays or pauses,
/// Esc closes.</summary>
public static class MvViewer
{
    public static async void Open(Mv mv, XamlRoot root, Action? closed = null)
    {
        var resume = App.Playback.IsPlaying;
        if (resume) App.Playback.TogglePause();
        var player = new MediaPlayer { AutoPlay = true, IsVideoFrameServerEnabled = true };
        player.CommandManager.IsEnabled = false;
        var canvas = new CanvasControl();
        CanvasRenderTarget? frame = null;
        var has = false;
        var queued = 0;
        player.VideoFrameAvailable += (_, _) =>
        {
            if (Interlocked.Exchange(ref queued, 1) == 0) canvas.DispatcherQueue.TryEnqueue(() => { queued = 0; canvas.Invalidate(); });
        };
        canvas.Draw += (sender, args) =>
        {
            var s = player.PlaybackSession;
            int vw = (int)s.NaturalVideoWidth, vh = (int)s.NaturalVideoHeight;
            float w = (float)sender.ActualWidth, h = (float)sender.ActualHeight;
            if (vw <= 0 || vh <= 0 || w <= 0 || h <= 0) return;
            if (frame is null || (int)frame.SizeInPixels.Width != vw || (int)frame.SizeInPixels.Height != vh)
            {
                frame?.Dispose();
                frame = new CanvasRenderTarget(sender.Device, vw, vh, 96);
                has = false;
            }
            try { player.CopyFrameToVideoSurface(frame); has = true; } catch (Exception) { }
            if (!has) return;
            var scale = Math.Min(w / vw, h / vh);
            float dw = vw * scale, dh = vh * scale;
            args.DrawingSession.DrawImage(frame, new global::Windows.Foundation.Rect((w - dw) / 2, (h - dh) / 2, dw, dh), new global::Windows.Foundation.Rect(0, 0, vw, vh));
        };

        var sheet = new Grid { Background = new SolidColorBrush(global::Windows.UI.Color.FromArgb(255, 0, 0, 0)), Width = root.Size.Width, Height = root.Size.Height, RequestedTheme = ElementTheme.Dark };
        sheet.Children.Add(canvas);
        var note = Ui.Text("", 15, null, Ink.White);
        note.HorizontalAlignment = HorizontalAlignment.Center;
        note.VerticalAlignment = VerticalAlignment.Center;
        sheet.Children.Add(note);
        var loading = new ProgressRing { Width = 28, Height = 28, IsActive = true, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        sheet.Children.Add(loading);
        var popup = new Microsoft.UI.Xaml.Controls.Primitives.Popup { XamlRoot = root, Child = sheet };
        var clock = canvas.DispatcherQueue.CreateTimer();

        void Close()
        {
            if (!popup.IsOpen) return;
            popup.IsOpen = false;
            clock.Stop();
            player.Pause();
            player.Source = null;
            player.Dispose();
            canvas.RemoveFromVisualTree();
            if (resume && !App.Playback.IsPlaying) App.Playback.TogglePause();
            closed?.Invoke();
        }

        var bar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Margin = new Thickness(16), VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Left };
        bar.Children.Add(Ui.GlassButton("chevron-back", "", Close, 34, "关闭（Esc）"));
        var name = Ui.Text(mv.Name, 15, Microsoft.UI.Text.FontWeights.SemiBold, Ink.White);
        name.VerticalAlignment = VerticalAlignment.Center;
        bar.Children.Add(name);
        sheet.Children.Add(bar);

        // The control card: play / pause, the seek bar, the time.
        var glyph = Ui.Glyph(IslandGlyphs.Kind.Pause, 15, Ink.White);
        glyph.HorizontalAlignment = HorizontalAlignment.Center;
        glyph.VerticalAlignment = VerticalAlignment.Center;
        var toggle = new Grid { Width = 36, Height = 36, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        toggle.Children.Add(glyph);
        void Toggle()
        {
            if (player.PlaybackSession.PlaybackState == MediaPlaybackState.Playing) player.Pause();
            else player.Play();
        }
        Ui.Pressable(toggle, Toggle);
        var seek = new SeekTrack { VerticalAlignment = VerticalAlignment.Center };
        seek.Seeked += f => player.PlaybackSession.Position = TimeSpan.FromMilliseconds(f * player.PlaybackSession.NaturalDuration.TotalMilliseconds);
        var time = Ui.Text("0:00 / 0:00", 12, null, Ink.White);
        time.VerticalAlignment = VerticalAlignment.Center;
        var row = new Grid { ColumnSpacing = 12, Padding = new Thickness(12, 6, 16, 6) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.Children.Add(toggle);
        Grid.SetColumn(seek, 1);
        row.Children.Add(seek);
        Grid.SetColumn(time, 2);
        row.Children.Add(time);
        var card = Glass.Make(row, 24);
        card.MaxWidth = 640;
        card.Margin = new Thickness(24, 0, 24, 22);
        card.VerticalAlignment = VerticalAlignment.Bottom;
        sheet.Children.Add(card);
        // A click on the picture plays or pauses.
        canvas.Tapped += (_, _) => Toggle();

        static string Clock(TimeSpan t) => $"{(int)t.TotalMinutes}:{t.Seconds:00}";
        bool? playing = null;
        clock.Interval = TimeSpan.FromMilliseconds(200);
        clock.Tick += (_, _) =>
        {
            var s = player.PlaybackSession;
            var d = s.NaturalDuration;
            if (d > TimeSpan.Zero) seek.Fraction = Math.Clamp(s.Position / d, 0, 1);
            time.Text = $"{Clock(s.Position)} / {Clock(d)}";
            loading.IsActive = s.PlaybackState is MediaPlaybackState.Opening or MediaPlaybackState.Buffering && note.Text.Length == 0;
            var now = s.PlaybackState == MediaPlaybackState.Playing;
            if (now != playing)
            {
                playing = now;
                glyph.Data = IslandGlyphs.Build(now ? IslandGlyphs.Kind.Pause : IslandGlyphs.Kind.Play, 15);
            }
        };
        clock.Start();

        sheet.KeyDown += (_, e) =>
        {
            if (e.Key == global::Windows.System.VirtualKey.Escape) { Close(); e.Handled = true; }
            else if (e.Key == global::Windows.System.VirtualKey.Space) { Toggle(); e.Handled = true; }
        };
        root.Changed += (_, _) => { sheet.Width = root.Size.Width; sheet.Height = root.Size.Height; };
        sheet.IsTabStop = true;
        // Keys reach the sheet once it can take focus, and again after a click on the picture or the card.
        sheet.Loaded += (_, _) => sheet.Focus(FocusState.Programmatic);
        sheet.PointerReleased += (_, _) => sheet.Focus(FocusState.Programmatic);
        popup.IsOpen = true;
        var url = await App.Netease.MvUrlAsync(mv.Id);
        if (!popup.IsOpen) return;
        if (url is null)
        {
            loading.IsActive = false;
            note.Text = "这支 MV 暂时无法播放";
            return;
        }
        player.MediaFailed += (_, _) => sheet.DispatcherQueue.TryEnqueue(() => note.Text = "这支 MV 暂时无法播放");
        player.Source = MediaSource.CreateFromUri(new Uri(url));
    }
}

/// <summary>A short video looping silently over a cover (the phone's LoopVideo: NetEase's moving covers), filling it; it
/// fades in once its first frame is there, and plays only while the song does.</summary>
public sealed partial class LoopVideo : Grid
{
    private readonly MediaPlayer _player = new() { IsMuted = true, IsLoopingEnabled = true, AutoPlay = false, IsVideoFrameServerEnabled = true };
    private readonly CanvasControl _canvas = new() { IsHitTestVisible = false };
    private CanvasRenderTarget? _frame;
    private bool _has;
    private int _queued;
    private bool _playing;

    private static readonly Dictionary<string, string> Known = [];

    /// <summary>The song's moving cover (NetEase, signed in), asked once per song; null when it has none.</summary>
    public static async Task<string?> UrlAsync(Song? song)
    {
        if (song is null || App.Account is null || GluSpot.Core.Library.Dj.IsVoice(song.Id) || !long.TryParse(song.Id, out _)) return null;
        if (!Known.TryGetValue(song.Id, out var url))
        {
            url = await App.Netease.DynamicCoverAsync(song.Id) ?? "";
            Known[song.Id] = url;
        }
        return url.Length > 0 ? url : null;
    }

    public LoopVideo(string url)
    {
        IsHitTestVisible = false;
        Opacity = 0;
        OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(700) };
        _player.CommandManager.IsEnabled = false;
        _player.AudioCategory = MediaPlayerAudioCategory.Movie;
        Children.Add(_canvas);
        _player.VideoFrameAvailable += (_, _) =>
        {
            if (Interlocked.Exchange(ref _queued, 1) == 0) DispatcherQueue.TryEnqueue(() => { _queued = 0; _canvas.Invalidate(); });
        };
        _canvas.Draw += (sender, args) =>
        {
            var s = _player.PlaybackSession;
            int vw = (int)s.NaturalVideoWidth, vh = (int)s.NaturalVideoHeight;
            float w = (float)sender.ActualWidth, h = (float)sender.ActualHeight;
            if (vw <= 0 || vh <= 0 || w <= 0 || h <= 0) return;
            if (_frame is null || (int)_frame.SizeInPixels.Width != vw || (int)_frame.SizeInPixels.Height != vh)
            {
                _frame?.Dispose();
                _frame = new CanvasRenderTarget(sender.Device, vw, vh, 96);
                _has = false;
            }
            try { _player.CopyFrameToVideoSurface(_frame); _has = true; } catch (Exception) { }
            if (!_has) return;
            // Filling the square: the middle of the picture.
            var scale = Math.Max(w / vw, h / vh);
            float dw = vw * scale, dh = vh * scale;
            args.DrawingSession.DrawImage(_frame, new global::Windows.Foundation.Rect((w - dw) / 2, (h - dh) / 2, dw, dh), new global::Windows.Foundation.Rect(0, 0, vw, vh));
            if (Opacity == 0) Opacity = 1;
        };
        _player.MediaOpened += (_, _) => DispatcherQueue.TryEnqueue(() => { if (_playing) _player.Play(); });
        _player.Source = MediaSource.CreateFromUri(new Uri(url));
        Unloaded += (_, _) => Stop();
    }

    public bool Playing
    {
        set
        {
            _playing = value;
            if (value) _player.Play();
            else _player.Pause();
        }
    }

    public void Stop()
    {
        _player.Pause();
        _player.Source = null;
        _canvas.RemoveFromVisualTree();
    }
}
