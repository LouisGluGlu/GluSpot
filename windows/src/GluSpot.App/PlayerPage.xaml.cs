using System.Numerics;
using GluSpot.Core.Colors;
using GluSpot.Core.Net;
using GluSpot.Core.Settings;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>The three layouts of button one, in their order.</summary>
public enum PlayerLayout { Cover, Lyrics, Queue }

public sealed partial class PlayerPage : UserControl
{
    private const double NarrowBelow = 760;
    private readonly DispatcherQueueTimer _clock;
    private readonly DispatcherQueueTimer _idle;
    private PlayerLayout _layout = PlayerLayout.Cover;
    private string? _coverUrl;
    private string? _queueShown;
    private GluSpot.Core.Lyrics.LyricSheet? _sheet;
    private bool _chromeShown = true;
    private bool _wall;
    private bool _playing;
    private bool? _glyphPlaying;

    public event EventHandler? CloseRequested;

    /// <summary>The empty strip of the top bar, which drags the window while the page is up.</summary>
    public UIElement DragRegion => DragArea;
    public FrameworkElement Bar => TopBar;
    private WindowKeys? _keys;
    /// <summary>The strip's buttons moved or changed (翻译 shown or hidden): the window cuts them out again.</summary>
    public event Action? HitsChanged;

    /// <summary>What takes a click on the top strip; everything else on it drags the window like a title bar.</summary>
    public IEnumerable<FrameworkElement> Hits =>
        CloseSlot.Children.OfType<FrameworkElement>()
            .Concat(RoamSlot.Visibility == Visibility.Visible ? RoamSlot.Children.OfType<FrameworkElement>() : [])
            .Concat(Buttons.Children.OfType<Button>())
            .Concat(_keys?.Hits ?? [])
            .Concat(RightSlot.Children.OfType<FrameworkElement>().Where(e => e != ButtonsSlot));

    public PlayerPage()
    {
        InitializeComponent();
        Page.SizeChanged += (_, e) => Zoom(e.NewSize);
        // The artist's name opens their page (the player goes up first).
        foreach (var name in new[] { SongArtist, HeaderArtist })
        {
            name.Tapped += (_, e) => { e.Handled = true; if (App.Playback.Current is { } song) ArtistPages.OpenArtist(song); };
            name.PointerEntered += (_, _) => name.TextDecorations = global::Windows.UI.Text.TextDecorations.Underline;
            name.PointerExited += (_, _) => name.TextDecorations = global::Windows.UI.Text.TextDecorations.None;
        }
        Side.SizeChanged += (_, _) => FitQueue();
        foreach (var e in new FrameworkElement[] { Lyrics, TopBar, Header, ControlCard }) e.SizeChanged += (_, _) => LyricEdges();
        Lyrics.LayoutUpdated += (_, _) => { if (_edgesDue) { _edgesDue = false; LyricEdges(); } };
        Header.RegisterPropertyChangedCallback(VisibilityProperty, (_, _) => _edgesDue = true);
        Side.RegisterPropertyChangedCallback(VisibilityProperty, (_, _) => _edgesDue = true);
        BuildChrome();
        var ui = DispatcherQueue.GetForCurrentThread();
        // Playing, words fill and rise once a frame, in step with the screen (the Mac's TimelineView), not on a
        // timer that drifts against a 120 or 144 Hz display. Paused, a slow timer keeps the bar and times right.
        _clock = ui.CreateTimer();
        _clock.Interval = TimeSpan.FromMilliseconds(100);
        _clock.Tick += (_, _) => Tick();
        _idle = ui.CreateTimer();
        _idle.Interval = TimeSpan.FromSeconds(5);
        _idle.IsRepeating = false;
        _idle.Tick += (_, _) => { if (App.Playback.IsPlaying) ShowChrome(false); };
        // The player reports its position coarsely and with jitter: words would rise in steps and twitch back.
        // Read once a frame (Tick): every reader of the frame sees the same moment, and the clock's easing goes at one
        // step a frame however many parts ask (it went faster or slower with the number of readers before).
        Lyrics.Position = () => _now >= 0 ? _now : Now();
        Sea.Position = Lyrics.Position;
        Lyrics.SeekRequested += (_, ms) => App.Playback.Seek(TimeSpan.FromMilliseconds(ms));
        Lyrics.ShowTranslation = App.Settings.ShowTranslation;
        SetTranslatePose(App.Settings.ShowTranslation, animate: false);
        App.Playback.StateChanged += (_, _) => ui.TryEnqueue(Refresh);
        App.Playback.ExtrasChanged += (_, _) => ui.TryEnqueue(RefreshExtras);
        ActualThemeChanged += (_, _) => RefreshExtras();
        Loaded += (_, _) => { Refresh(); RefreshExtras(); };
    }

    public bool IsOpen { get; private set; }

    /// <summary>For the walk-through: the close key's centre in the page, and whether an element is part of it.</summary>
    public global::Windows.Foundation.Point CloseKeyCentre()
    {
        var p = CloseSlot.TransformToVisual(this).TransformPoint(default);
        return new(p.X + CloseSlot.ActualWidth / 2, p.Y + CloseSlot.ActualHeight / 2);
    }

    public bool IsCloseKey(UIElement? e)
    {
        for (DependencyObject? d = e; d is not null; d = VisualTreeHelper.GetParent(d))
            if (d == CloseSlot) return true;
        return false;
    }

    private Microsoft.UI.Xaml.Shapes.Path _playGlyph = null!;
    private readonly IconView _layoutIcon = Icons.Make("image", 17);
    private readonly IconView _wallIcon = Icons.Make("grid-outline", 16);

    /// <summary>The Mac's chrome: a glass chevron capsule, the buttons in one glass capsule with 变为灵动岛 beside it,
    /// and the control card on glass with drawn transport glyphs.</summary>
    private void BuildChrome()
    {
        var chevron = Icons.Make("chevron-up", 16);
        LayoutSlot.Children.Add(_layoutIcon);
        DeviceSlot.Children.Add(Icons.Make("volume-high", 17));
        foreach (var b in new Button[] { TranslateButton, LayoutButton, WallButton, DeviceButton, MoreButton })
        {
            Ui.Springy(b, 0.94f);
            Glass.Round(b, 17);
        }
        Glass.Round(QualityBadge, 12);
        // 音质: the badge shows what came; tapping it picks another, the song carrying on where it is (MacPlayerControls).
        var levels = new MenuFlyout { Placement = FlyoutPlacementMode.Top };
        levels.Opening += (_, _) =>
        {
            _idle.Stop();
            levels.Items.Clear();
            // From Bilibili (补全音源): the upload's own tracks, not the platform's levels.
            if (App.Playback.Stream is { Level: "bili" } && App.Playback.Queue.Current is { } now && App.Bili?.Choice(now.Id) is { } bili)
            {
                levels.Items.Add(new MenuFlyoutItem { Text = "哔哩哔哩音轨", IsEnabled = false });
                foreach (var t in bili.Streams)
                {
                    var item = new ToggleMenuFlyoutItem { Text = t.Label, IsChecked = t.Id == bili.Stream.Id };
                    item.Click += async (_, _) => await App.Playback.PickBiliAsync(t.Id);
                    levels.Items.Add(item);
                }
                return;
            }
            levels.Items.Add(new MenuFlyoutItem { Text = "选择音质（实际音质取决于会员和版权）", IsEnabled = false });
            foreach (var (key, label) in Quality.Levels)
            {
                var item = new ToggleMenuFlyoutItem { Text = label, IsChecked = key == App.Playback.Level };
                item.Click += async (_, _) =>
                {
                    App.Settings.SetString(SettingKeys.Quality, key);
                    App.Settings.Save();
                    await App.Playback.ChangeLevelAsync(key);
                };
                levels.Items.Add(item);
            }
        };
        FlyoutBase.SetAttachedFlyout(QualityBadge, levels);
        QualityBadge.Background ??= Ink.Fill(10);
        Ui.Pressable(QualityBadge, () =>
        {
            if (App.Playback.Following is { } f) { Followed(f); return; }
            FlyoutBase.ShowAttachedFlyout(QualityBadge);
        });
        ToolTipService.SetToolTip(QualityBadge, "切换音质");
        WallSlot.Children.Add(_wallIcon);
        MoreSlot.Children.Add(Icons.Make("ellipsis-horizontal", 17));
        var close = new Grid { Width = 40, Height = 34, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        close.Children.Add(chevron);
        var closeGlass = Glass.Make(close, 17);
        ToolTipService.SetToolTip(closeGlass, "收起播放页（Esc）");
        Ui.Pressable(closeGlass, () => CloseRequested?.Invoke(this, EventArgs.Empty));
        CloseSlot.Children.Add(closeGlass);

        ButtonsSlot.Child = null;
        ButtonsSlot.Child = Glass.Make(Buttons, 17);
        // 方案 A: the window's keys close the page's capsule, after a hairline.
        Buttons.Children.Add(new Microsoft.UI.Xaml.Shapes.Rectangle { Width = 1, Height = 16, Margin = new Thickness(4, 0, 4, 0), Fill = Ink.Fill(18), VerticalAlignment = VerticalAlignment.Center });
        _keys = new WindowKeys(glass: false);
        Buttons.Children.Add(_keys);
        Buttons.SizeChanged += (_, _) => HitsChanged?.Invoke();
        RightSlot.SizeChanged += (_, _) => HitsChanged?.Invoke();
        CloseSlot.SizeChanged += (_, _) => HitsChanged?.Invoke();
        RoamSlot.SizeChanged += (_, _) => HitsChanged?.Invoke();
        BuildRoam();

        ControlCard.Children.Remove(CardContent);
        _cardGlass = Glass.Make(CardContent, 26);
        // The card fades and moves (OpacityTransition, Translation); the glass inside is what is drawn scaled.
        _cardZoom.Children.Add(_cardGlass);
        ControlCard.Children.Add(_cardZoom);
        _cardZoom.SizeChanged += (_, e) => ControlCard.Height = e.NewSize.Height * _k;
        Elapsed.Foreground = Remaining.Foreground = Ink.Secondary;
        QualityText.Foreground = Ink.Primary;
        QualityBadge.Background = Ink.Fill(10);
        SeekBar.Seeked += f =>
        {
            var duration = App.Playback.Duration;
            if (duration > TimeSpan.Zero) App.Playback.Seek(duration * f);
        };
        SeekBar.Dragging += f => Times(App.Playback.Duration * f, App.Playback.Duration);

        const double size = 26;
        Transport.Spacing = size * 1.4;
        Transport.Children.Add(Key(Ui.Twin(false, size, Ink.Primary), size * 1.6, () => _ = App.Playback.PreviousAsync(), "上一首（Ctrl+←）"));
        _playGlyph = Ui.Glyph(IslandGlyphs.Kind.Play, size * 1.5, Ink.Primary);
        Transport.Children.Add(Key(_playGlyph, size * 2, () => App.Playback.TogglePause(), "播放 / 暂停（空格）"));
        Transport.Children.Add(Key(Ui.Twin(true, size, Ink.Primary), size * 1.6, () => _ = App.Playback.NextAsync(), "下一首（Ctrl+→）"));
    }

    private static Grid Key(Microsoft.UI.Xaml.Shapes.Path glyph, double width, Action tap, string tip)
    {
        glyph.HorizontalAlignment = HorizontalAlignment.Center;
        glyph.VerticalAlignment = VerticalAlignment.Center;
        var hit = new Grid { Width = width, Height = 56, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        hit.Children.Add(glyph);
        ToolTipService.SetToolTip(hit, tip);
        Ui.Pressable(hit, tap);
        return hit;
    }

    private void Times(TimeSpan pos, TimeSpan duration)
    {
        Elapsed.Text = Format.Clock(pos);
        Remaining.Text = "-" + Format.Clock(duration - pos);
    }

    private bool _framed;

    /// <summary>Per frame while open and playing; the slow timer otherwise.</summary>
    private void Clock()
    {
        var frames = IsOpen && App.Playback.IsPlaying;
        if (frames != _framed)
        {
            _framed = frames;
            if (frames) Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += OnFrame;
            else Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= OnFrame;
        }
        if (IsOpen && !frames) _clock.Start(); else _clock.Stop();
    }

    private void OnFrame(object? sender, object e) => Tick();

    public void Opened()
    {
        IsOpen = true;
        Clock();
        Wake();
        Refresh();
        Apply();
    }

    public void Closed()
    {
        IsOpen = false;
        Refresh();
        Clock();
        _idle.Stop();
    }

    /// <summary>CI's walk-through (<c>--smoke</c>): sample lyrics, every layout, the clock and the translation mark.</summary>
    /// <summary>The walk-through's narrow pass: the made-up lyrics (<paramref name="lyrics"/>) or the cover alone.</summary>
    private GluSpot.Core.Lyrics.LyricSheet? _smokeSheet;

    public void SmokeLayout(bool lyrics)
    {
        _smoking = lyrics;
        if (lyrics && _smokeSheet is { } sheet) { _sheet = sheet; Lyrics.SetLyrics(sheet); }
        _layout = lyrics ? PlayerLayout.Lyrics : PlayerLayout.Cover;
        Apply();
        for (var i = 0; i < 3; i++) Lyrics.Tick();
    }

    public async Task SmokeAsync(Action<string>? shot = null)
    {
        _smoking = true;
        // Enough lines to reach both faded ends of the view.
        var yrc = "[0,2000](0,1000,0)你(1000,1000,0)好 (High)\n[2500,2000](2500,1000,0)Hello (3500,1000,0)world\n"
            + string.Join("\n", Enumerable.Range(0, 14).Select(i => $"[{5000 + i * 2500},2000]({5000 + i * 2500},1000,0)Line ({6000 + i * 2500},1000,0){i + 3}"));
        _sheet = _smokeSheet = GluSpot.Core.Lyrics.LyricSheet.Parse(new GluSpot.Core.Lyrics.LyricSource(yrc, "", "[00:00.00]你好\n[00:02.50]世界"));
        Lyrics.SetLyrics(_sheet);
        _layout = PlayerLayout.Lyrics;
        Apply();
        for (var i = 0; i < 10; i++)
        {
            Lyrics.Tick();
            await Task.Delay(100);
        }
        shot?.Invoke("lyrics");
        CrashLog.Write("smoke", "lyrics: " + Lyrics.Describe());
        OnTranslate(this, new RoutedEventArgs());
        await Task.Delay(700);
        shot?.Invoke("lyrics-translate-turned");
        OnTranslate(this, new RoutedEventArgs());
        // A held word being sung now: its letters float one by one and glow (Reading.Glyph).
        var now = Lyrics.Position();
        var held = GluSpot.Core.Lyrics.LyricSheet.Parse(new GluSpot.Core.Lyrics.LyricSource(
            $"[{now - 400},3000]({now - 400},2400,0)Forever ({now + 2000},600,0)young", "", ""));
        Lyrics.SetLyrics(held);
        for (var i = 0; i < 9; i++)
        {
            Lyrics.Tick();
            await Task.Delay(100);
        }
        shot?.Invoke("lyrics-held");
        Lyrics.SetLyrics(_sheet);
        _layout = PlayerLayout.Queue;
        Apply();
        await Task.Delay(300);
        _layout = PlayerLayout.Cover;
        Apply();
        ShowChrome(false);
        ShowChrome(true);
        var fake = Enumerable.Range(0, 14).Select(i => new Song($"{i}", $"歌 {i}", $"歌手 {i % 5}", $"专辑 {i % 7}", $"https://p1.music.126.net/smoke/{i % 7}.jpg", 200_000)).ToList();
        _wall = true;
        Wall.Show(AlbumWall.AlbumsOf(fake), fake[3], WallEntrance.Button);
        Apply();
        await Task.Delay(800);
        Wall.GoBack();
        Sea.SetDynamic(new List<GluSpot.Core.Colors.Swatch> { new(Rgb.Hsv(200, 0.7, 0.7), 0.6), new(Rgb.Hsv(20, 0.8, 0.8), 0.4) }, true, true);
        await Task.Delay(1200);
        if (_wall) OnWallLeave(this, EventArgs.Empty);
        _smoking = false;
    }

    // 专辑块: only for a queue of more than ten songs (desktop spec; 私人漫游 comes with roaming).

    private static bool WallAllowed => App.Playback.Queue.Songs.Count > 10;

    private void OnWallButton(object sender, RoutedEventArgs e)
    {
        if (_wall) Wall.GoBack();
        else if (WallAllowed) EnterWall(WallEntrance.Button);
    }

    /// <summary>The mouse wheel over the cover: up grows it, down shrinks it, straight into the wall.</summary>
    private void OnCoverWheel(object sender, PointerRoutedEventArgs e)
    {
        // A touchpad scrolls as usual; only a mouse wheel's notch goes into the wall (MacPlayerPage.listenWheel).
        var pt = e.GetCurrentPoint(Cover);
        if (Wheel.Precise(pt) || pt.Properties.IsHorizontalMouseWheel) return;
        e.Handled = true;
        var up = pt.Properties.MouseWheelDelta > 0;
        if (WallAllowed) { EnterWall(up ? WallEntrance.Grow : WallEntrance.Shrink); return; }
        // Without a long enough queue it only gives a little, and springs back.
        if (_entering) return;
        CoverTo(up ? 1.04f : 0.96f, new Spring(0.2, 1));
        Later(200, () => CoverTo(Rest, Motion.Bouncy));
    }

    private bool _entering;

    /// <summary>The cover keeps going on its own — up to its cap, or down as the covers come in — then the wall fades in
    /// over 0.18 s (MacPlayerPage.enter).</summary>
    public void EnterWall(WallEntrance entrance)
    {
        if (_wall || _entering) return;
        if (entrance == WallEntrance.Button || CoverColumn.Visibility != Visibility.Visible) { ShowWall(entrance); return; }
        _entering = true;
        var grow = entrance == WallEntrance.Grow;
        CoverTo(grow ? 1.42f : 0.62f, new Spring(0.34, grow ? 0.72 : 0.8), force: true);
        Later(260, () => { _entering = false; ShowWall(entrance); });
    }

    private void ShowWall(WallEntrance entrance)
    {
        _wall = true;
        Wall.Opacity = 0;
        Wall.Show(AlbumWall.AlbumsOf(App.Playback.Queue.Songs), App.Playback.Current, entrance);
        Apply();
        DispatcherQueue.GetForCurrentThread().TryEnqueue(DispatcherQueuePriority.Low, () => Wall.Opacity = 1);
        // The cover is back at rest underneath for when the wall goes.
        Cover.Scale = Vector3.One;
        _coverScale = 1;
    }

    private bool _translateShown = true;

    /// <summary>The translate button comes and goes with a fade and a scale from 0.8 (the Mac's
    /// .opacity.combined(with: .scale(0.8))); it leaves the capsule only once it has faded.</summary>
    private void ShowTranslate(bool show)
    {
        if (show == _translateShown) return;
        _translateShown = show;
        // Its own size: while collapsed it has none to measure.
        TranslateButton.CenterPoint = new System.Numerics.Vector3(20, 17, 0);
        if (show)
        {
            TranslateButton.Visibility = Visibility.Visible;
            TranslateButton.Scale = new System.Numerics.Vector3(0.8f, 0.8f, 1);
            Motion.To(TranslateButton, "Scale", System.Numerics.Vector3.One, Motion.Snappy);
            Motion.FadeIn(TranslateButton, 180);
            return;
        }
        Motion.To(TranslateButton, "Scale", new System.Numerics.Vector3(0.8f, 0.8f, 1), Motion.Snappy);
        Motion.FadeOut(TranslateButton, 150);
        Later(160, () => { if (!_translateShown) TranslateButton.Visibility = Visibility.Collapsed; });
    }

    private void Later(int ms, Action then)
    {
        var t = DispatcherQueue.GetForCurrentThread().CreateTimer();
        t.Interval = TimeSpan.FromMilliseconds(ms);
        t.IsRepeating = false;
        t.Tick += (_, _) => then();
        t.Start();
    }

    private void OnWallAlbum(object? sender, GluSpot.Core.Library.WallAlbum album)
    {
        var songs = App.Playback.Queue.Songs;
        var pick = album.Songs.Select(e => e.Song).FirstOrDefault(s => songs.Any(q => q.Id == s.Id)) ?? album.Top;
        for (var i = 0; i < songs.Count; i++)
            if (songs[i].Id == pick.Id) { _ = App.Playback.JumpAsync(i); return; }
    }

    /// <summary>Back from the wall: the cover lands a little large and settles.</summary>
    private void OnWallLeave(object? sender, EventArgs e)
    {
        // The wall fades out over 0.18 s while the page comes back under it; the cover lands a little large and
        // settles on .appleBouncy.
        _wall = false;
        Wall.Opacity = 0;
        Wall.IsHitTestVisible = false;
        Apply();
        Wall.Visibility = Visibility.Visible;
        Cover.CenterPoint = new Vector3((float)Cover.ActualWidth / 2, (float)Cover.ActualHeight / 2, 0);
        Cover.Scale = new Vector3(1.12f, 1.12f, 1);
        _coverScale = 1.12f;
        Later(50, () => CoverTo(Rest, Motion.Bouncy));
        Later(200, () =>
        {
            Wall.IsHitTestVisible = true;
            if (!_wall) Wall.Visibility = Visibility.Collapsed;
        });
        DispatcherQueue.GetForCurrentThread().TryEnqueue(DispatcherQueuePriority.Low, Refresh);
    }

    // Layouts

    /// <summary>No lyrics: 专辑外歌词 shows the cover instead, and button one toggles 仅专辑封面 ↔ 播放列表. While they are
    /// still on their way it stays, with the lyrics' skeleton.</summary>
    private PlayerLayout Effective => _layout == PlayerLayout.Lyrics && !HasLyrics ? PlayerLayout.Cover : _layout;

    private bool HasLyrics => _smoking ? _sheet!.Lines.Count > 0 : App.Playback.Lyrics.Lines.Count > 0 || App.Playback.LyricsLoading;
    /// <summary>The walk-through shows made-up lyrics with no song playing.</summary>
    private bool _smoking;

    public void NextLayout()
    {
        // In 专辑块 button one returns to the layout.
        if (_wall) { Wall.GoBack(); return; }
        var lyrics = HasLyrics;
        _layout = Effective switch
        {
            PlayerLayout.Cover => lyrics ? PlayerLayout.Lyrics : PlayerLayout.Queue,
            PlayerLayout.Lyrics => PlayerLayout.Queue,
            _ => PlayerLayout.Cover,
        };
        // The cover travels to its new place and size on a spring (the Mac's matched geometry); the lyrics or the
        // queue come in beside it.
        var before = CoverColumn.Visibility == Visibility.Visible && Cover.ActualWidth > 0 ? BodyRect(Cover) : (global::Windows.Foundation.Rect?)null;
        var card = BodyRect(ControlCard);
        var header = Header.Visibility == Visibility.Visible;
        // The phone's page: the cover is either big or the 56 one in the song row at the top; it travels between them.
        var small = header && HeaderCover.ActualWidth > 0 ? BodyRect(HeaderCover) : (global::Windows.Foundation.Rect?)null;
        var sideBefore = Side.Visibility == Visibility.Visible;
        Apply();
        Body.UpdateLayout();
        // The control card moves to its new place on the same spring rather than jumping between columns.
        var cardTo = BodyRect(ControlCard);
        if (card.Width > 0 && (Math.Abs(card.X - cardTo.X) > 0.5 || Math.Abs(card.Width - cardTo.Width) > 0.5))
        {
            ControlCard.Translation = new Vector3((float)(card.X + card.Width / 2 - (cardTo.X + cardTo.Width / 2)), (float)(card.Y - cardTo.Y), 0);
            Motion.To(ControlCard, "Translation", Vector3.Zero, Motion.Snappy);
        }
        if (!header && Header.Visibility == Visibility.Visible) Motion.FadeIn(Header, 220);
        if (Header.Visibility == Visibility.Visible && before is { } big && HeaderCover.ActualWidth > 0)
        {
            // Big → the song row: the small cover starts where the big one was, at its size, and settles into the row.
            var row = BodyRect(HeaderCover);
            var s = (float)(big.Width / row.Width);
            HeaderCover.CenterPoint = new Vector3((float)row.Width / 2, (float)row.Height / 2, 0);
            HeaderCover.Translation = new Vector3((float)(big.X + big.Width / 2 - (row.X + row.Width / 2)), (float)(big.Y + big.Height / 2 - (row.Y + row.Height / 2)), 0);
            HeaderCover.Scale = new Vector3(s, s, 1);
            Motion.To(HeaderCover, "Translation", Vector3.Zero, Motion.Snappy);
            Motion.To(HeaderCover, "Scale", Vector3.One, Motion.Snappy);
            Motion.Arrive(Side, 0, 40, Motion.Snappy, 260);
            return;
        }
        if (sideBefore && Side.Visibility == Visibility.Visible && before is null && CoverColumn.Visibility != Visibility.Visible)
        {
            // 歌词 ↔ 播放列表 on the phone's page: the content changes in place, coming up softly.
            Motion.Arrive(Side, 0, 24, Motion.Snappy, 220);
            return;
        }
        // The song row → big: the cover grows out of the small one; the title comes up under it.
        before ??= small;
        if (small is not null && CoverColumn.Visibility == Visibility.Visible) Motion.FadeIn(TitleBlock, 260);
        if (before is not { } from) return;
        if (CoverColumn.Visibility != Visibility.Visible || Cover.ActualWidth <= 0) return;
        var to = BodyRect(Cover);
        var k = (float)(from.Width / to.Width);
        var origin = Cover.TransformToVisual(CoverColumn).TransformPoint(default);
        CoverColumn.CenterPoint = new Vector3((float)(origin.X + to.Width / 2), (float)(origin.Y + to.Height / 2), 0);
        CoverColumn.Translation = new Vector3((float)(from.X + from.Width / 2 - (to.X + to.Width / 2)), (float)(from.Y + from.Height / 2 - (to.Y + to.Height / 2)), 0);
        CoverColumn.Scale = new Vector3(k, k, 1);
        // The Mac's matched geometry rides the layout's own spring (.appleSnappy).
        Motion.To(CoverColumn, "Translation", Vector3.Zero, Motion.Snappy);
        Motion.To(CoverColumn, "Scale", Vector3.One, Motion.Snappy);
        if (Side.Visibility == Visibility.Visible) Motion.Arrive(Side, 48, 0, Motion.Snappy);
    }

    private global::Windows.Foundation.Rect BodyRect(FrameworkElement e)
    {
        var p = e.TransformToVisual(Body).TransformPoint(default);
        return new global::Windows.Foundation.Rect(p.X, p.Y, e.ActualWidth, e.ActualHeight);
    }

    /// <summary>The page's scale: 1 up to the default window (1180 × 760), then as the window grows, at most 2.</summary>
    private double _k = 1;
    private const double BaseWidth = 1180, BaseHeight = 760;

    /// <summary>A window larger than the default one grows the page's keys, control card, queue, title and lyrics with
    /// it. The keys, the card and the queue are drawn scaled (vector shapes and text, sharp at any scale); the cover,
    /// the title and the lyrics are laid out at their size.</summary>
    private void Zoom(global::Windows.Foundation.Size size)
    {
        if (size.Width <= 0 || size.Height <= 0) return;
        _k = Math.Clamp(Math.Min(size.Width / BaseWidth, size.Height / BaseHeight), 1, 2);
        Page.RowDefinitions[0].Height = new GridLength(66 * _k);
        TopBarZoom.HorizontalAlignment = HorizontalAlignment.Left;
        TopBarZoom.VerticalAlignment = VerticalAlignment.Top;
        TopBarZoom.Height = 66;
        TopBarZoom.Width = size.Width / _k;
        TopBarZoom.RenderTransform = new ScaleTransform { ScaleX = _k, ScaleY = _k };
        _cardZoom.RenderTransform = new ScaleTransform { ScaleX = _k, ScaleY = _k };
        Lyrics.Zoom = _k;
        FitQueue();
        Apply();
    }

    private readonly Grid _cardZoom = new() { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };

    /// <summary>The control card <paramref name="width"/> wide at the default size; it takes the room of its scaled glass.</summary>
    private void CardWidth(double width)
    {
        _cardZoom.Width = width;
        ControlCard.Width = width * _k;
        if (_cardZoom.ActualHeight > 0) ControlCard.Height = _cardZoom.ActualHeight * _k;
    }

    private void FitQueue()
    {
        var w = Side.ActualWidth - Side.Padding.Left - Side.Padding.Right;
        if (w <= 0 || Side.ActualHeight <= 0) return;
        QueueList.HorizontalAlignment = HorizontalAlignment.Left;
        QueueList.VerticalAlignment = VerticalAlignment.Top;
        QueueList.Width = w / _k;
        QueueList.Height = Side.ActualHeight / _k;
        QueueList.RenderTransform = new ScaleTransform { ScaleX = _k, ScaleY = _k };
    }


    private void OnLayout(object sender, RoutedEventArgs e) => NextLayout();
    private void OnCoverTapped(object sender, TappedRoutedEventArgs e) => NextLayout();
    private void OnBodySizeChanged(object sender, SizeChangedEventArgs e) => Apply();

    private void Apply()
    {
        var layout = Effective;
        var w = Body.ActualWidth;
        var h = Body.ActualHeight;
        if (w <= 0 || h <= 0) return;
        var narrow = w < NarrowBelow;
        var side = layout != PlayerLayout.Cover;

        Wall.Visibility = _wall ? Visibility.Visible : Visibility.Collapsed;
        Swap(_wallIcon, _wall ? "apps" : "grid-outline");
        WallButton.Opacity = WallAllowed || _wall ? 1 : 0.35;
        ToolTipService.SetToolTip(WallButton, _wall ? "退出专辑块" : WallAllowed ? "专辑块（在封面上滚动滚轮也可进入）" : "专辑块需要超过 10 首的播放列表");
        if (_wall)
        {
            CoverColumn.Visibility = Visibility.Collapsed;
            Header.Visibility = Visibility.Collapsed;
            Side.Visibility = Visibility.Collapsed;
            ShowTranslate(false);
            Grid.SetColumn(ControlCard, 0);
            Grid.SetColumnSpan(ControlCard, 2);
            CardWidth(Math.Min(560, Math.Max(280, (w - 40) / _k)));
            return;
        }
        Swap(_layoutIcon, layout switch { PlayerLayout.Cover => "image", PlayerLayout.Lyrics => "chatbubble-ellipses", _ => "list-outline" });
        ToolTipService.SetToolTip(LayoutButton, $"{Label(layout)} · 点击切换版式（Tab）");
        ShowTranslate(layout == PlayerLayout.Lyrics);

        Side.Visibility = side ? Visibility.Visible : Visibility.Collapsed;
        Lyrics.Visibility = layout == PlayerLayout.Lyrics ? Visibility.Visible : Visibility.Collapsed;
        QueueList.Visibility = layout == PlayerLayout.Queue ? Visibility.Visible : Visibility.Collapsed;
        Header.Visibility = side && narrow ? Visibility.Visible : Visibility.Collapsed;
        CoverColumn.Visibility = side && narrow ? Visibility.Collapsed : Visibility.Visible;

        if (side && narrow)
        {
            Grid.SetColumn(Side, 0);
            Grid.SetColumnSpan(Side, 2);
            Side.Margin = new Thickness(22, 72, 0, 0);
            Side.Padding = new Thickness(0, 0, 22, 0);
        }
        else
        {
            Grid.SetColumn(Side, 1);
            Grid.SetColumnSpan(Side, 1);
            Side.Margin = new Thickness(0);
            Side.Padding = new Thickness(0, 0, (layout == PlayerLayout.Queue ? 32 : 40) * _k, 0);
        }

        if (side && !narrow)
        {
            // The left column's cover: as large as the column allows, with the title under it.
            var coverSide = Math.Max(160, Math.Min(w * 0.42 - 72 * _k, h - (62 + 150) * _k));
            Grid.SetColumnSpan(CoverColumn, 1);
            SizeCover(coverSide);
            SetTitleAlign(center: false, coverSide);
            Grid.SetColumn(ControlCard, 1);
            Grid.SetColumnSpan(ControlCard, 1);
        }
        else if (!side)
        {
            var coverSide = Math.Min(w - 80, Math.Min(h * (narrow ? 0.5 : 0.52), 520 * _k));
            Grid.SetColumnSpan(CoverColumn, 2);
            SizeCover(coverSide);
            SetTitleAlign(center: true, coverSide);
            Grid.SetColumn(ControlCard, 0);
            Grid.SetColumnSpan(ControlCard, 2);
            CoverColumn.Margin = new Thickness(0, 0, 0, 150 * _k);
        }
        else
        {
            Grid.SetColumn(ControlCard, 0);
            Grid.SetColumnSpan(ControlCard, 2);
        }
        if (side && !narrow) CoverColumn.Margin = new Thickness(0);
        CardWidth(Math.Min(narrow ? double.PositiveInfinity : 560, Math.Max(280, ((side && !narrow ? w * 0.58 : w) - 40) / _k)));
        PhoneForm(narrow, side, w, h);
        if (layout == PlayerLayout.Queue) ShowQueue();
        if (!_chromeShown) Grown(Motion.Snappy);
    }

    private float _coverScale = 1;
    private Border? _cardGlass;

    /// <summary>The phone's portrait page (PlayerPage.middle / controls) for a narrow window: the cover as wide as the page
    /// allows with the title left-aligned under it; with lyrics or the queue a 56 cover and the song in a row at the top;
    /// the controls on a card 20 from the sides and 12 from the bottom, corners 30, the three keys sharing its width.</summary>
    /// <summary>The lyrics fade out below the page's keys (and the narrow header) and above its control card.</summary>
    private bool _edgesDue = true;

    private void LyricEdges()
    {
        if (Lyrics.ActualHeight <= 0 || Lyrics.XamlRoot is null) return;
        double Bottom(FrameworkElement e) => e.Visibility == Visibility.Visible && e.ActualHeight > 0
            ? e.TransformToVisual(Lyrics).TransformPoint(new global::Windows.Foundation.Point(0, e.ActualHeight)).Y : 0;
        var top = Math.Max(Bottom(TopBar), Bottom(Header));
        var card = ControlCard.Visibility == Visibility.Visible && ControlCard.ActualHeight > 0
            ? Lyrics.ActualHeight - ControlCard.TransformToVisual(Lyrics).TransformPoint(default).Y : 0;
        Lyrics.Insets(top + 4, card + 4);
    }

    private void PhoneForm(bool narrow, bool side, double w, double h)
    {
        ControlCard.Margin = narrow ? new Thickness(20, 0, 20, 12) : new Thickness(20, 0, 20, 18 * _k);
        if (_cardGlass is not null) Glass.SetRadius(_cardGlass, narrow ? 30 : 26);
        Transport.Spacing = narrow ? Math.Max(36, (ControlCard.Width - 36) / 3 - 52) : 26 * 1.4;
        Transport.Height = narrow ? 72 : 56;
        SongTitle.FontSize = narrow ? 22 : 24 * _k;
        SongArtist.FontSize = 18 * _k;
        CoverColumn.Spacing = 18 * _k;
        TitleBlock.Spacing = 4 * _k;
        if (!narrow || side) return;
        var card = ControlCard.ActualHeight > 0 ? ControlCard.ActualHeight + 12 : 160;
        var big = Math.Max(80, Math.Min(w - 64, h - card - 28 - 56 - 24));
        SizeCover(big);
        SetTitleAlign(center: false, big);
        TitleBlock.Width = Math.Max(big, w - 64);
        CoverColumn.Margin = new Thickness(0, 0, 0, card);
    }

    /// <summary>The cover's size on a spring, started only when the target changes (restarting it on every refresh
    /// would throw away its speed).</summary>
    private void CoverTo(float scale, Spring s, bool force = false)
    {
        if (!force && Math.Abs(scale - _coverScale) < 0.001) return;
        _coverScale = scale;
        Cover.CenterPoint = new Vector3((float)Cover.ActualWidth / 2, (float)Cover.ActualHeight / 2, 0);
        Motion.To(Cover, "Scale", new Vector3(scale, scale, 1), s);
    }

    /// <summary>A new symbol comes in as an SF Symbol's replace does.</summary>
    private static void Swap(IconView icon, string symbol)
    {
        if (icon.Symbol == symbol) return;
        icon.Symbol = symbol;
        if (icon.ActualWidth > 0) Motion.Replaced(icon);
    }

    private static string Label(PlayerLayout l) => l switch
    {
        PlayerLayout.Cover => "仅专辑封面",
        PlayerLayout.Lyrics => "专辑外歌词",
        _ => "播放列表",
    };

    private void SizeCover(double side)
    {
        Cover.Width = side;
        Cover.Height = side;
        Cover.CornerRadius = new CornerRadius(side * 0.06);
        TitleBlock.Width = side;
    }

    private void SetTitleAlign(bool center, double side)
    {
        var a = center ? TextAlignment.Center : TextAlignment.Left;
        SongTitle.TextAlignment = a;
        SongArtist.TextAlignment = a;
        TitleBlock.Width = center ? Math.Max(side, 320 * _k) : side;
    }

    // Song

    private string? _songId;
    private int _songIndex = -1;

    /// <summary>A song change pushes the cover and the title in from the side it came from: from the right for a
    /// later song, from the left for an earlier one (the phone's `.push`, .compose(0.86, 340) / (0.86, 380)).</summary>
    private void Push(int direction, ImageSource? oldCover)
    {
        var w = (float)Math.Max(1, Cover.ActualWidth);
        CoverOld.Source = oldCover;
        CoverOld.Visibility = oldCover is null ? Visibility.Collapsed : Visibility.Visible;
        CoverOld.Translation = Vector3.Zero;
        Motion.To(CoverOld, "Translation", new Vector3(-direction * w, 0, 0), Spring.Compose(0.86, 340));
        CoverImage.Translation = new Vector3(direction * w, 0, 0);
        Motion.To(CoverImage, "Translation", Vector3.Zero, Spring.Compose(0.86, 340));
        foreach (var t in new FrameworkElement[] { TitleBlock, Header })
        {
            t.Translation = new Vector3(direction * 48, 0, 0);
            Motion.To(t, "Translation", t == TitleBlock ? _titleRest : Vector3.Zero, Spring.Compose(0.86, 380));
            Motion.FadeIn(t, 260);
        }
    }

    /// <summary>The badge while following another player: what is followed and how well. 网易云 opened normally gives no
    /// position to Windows, so it is counted from the song's start; opening it again with its debugging port gives its
    /// own position and seek.</summary>
    private void Followed(GluSpot.Windows.ExternalPlayer f)
    {
        var panel = new StackPanel { Spacing = 10, MaxWidth = 300 };
        var text = f.App == "qq"
            ? "正在跟随 QQ 音乐：歌曲、进度和播放键都同步。QQ 音乐不接受别的程序调整进度，拖动进度请在 QQ 音乐里操作。"
            : f.Exact
                ? "正在跟随网易云音乐：歌曲、进度、拖动和播放键都同步。"
                : "网易云音乐没有把进度告诉系统，这里只能从每首歌开始时估算，中途拖动过就会对不上。重新打开网易云音乐后，进度和拖动都能精确同步（当前播放会中断一下）。";
        panel.Children.Add(new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap, FontSize = 13 });
        var flyout = new Flyout { Content = panel };
        if (f.App == "netease" && !f.Exact)
        {
            var again = new Button { Content = "重新打开网易云音乐", HorizontalAlignment = HorizontalAlignment.Right };
            again.Click += async (_, _) =>
            {
                again.IsEnabled = false;
                var ok = await GluSpot.Windows.NeteaseBridge.RelaunchAsync();
                flyout.Hide();
                if (!ok) App.Window?.ShowError("没有找到网易云音乐");
            };
            panel.Children.Add(again);
        }
        flyout.ShowAt(QualityBadge);
    }

    private void Refresh()
    {
        var p = App.Playback;
        var song = p.Current;
        if (song?.Id != _songId)
        {
            var index = p.Queue.Index;
            var pushed = _songId is not null && song is not null && IsOpen;
            var direction = _songIndex >= 0 && index >= 0 && index < _songIndex ? -1 : 1;
            var old = CoverImage.Source;
            _songId = song?.Id;
            _songIndex = index;
            if (pushed)
            {
                _coverUrl = song!.ArtworkUrl;
                CoverImage.Source = Format.Cover(_coverUrl ?? "", 800);
                HeaderImage.Source = Format.Cover(_coverUrl ?? "", 120);
                Push(direction, old);
            }
        }
        SongTitle.Text = song?.Title ?? "未在播放";
        SongArtist.Text = song is null ? "" : p.Trial ? $"{song.Artist} · 试听片段" : song.Artist;
        Speaking(song);
        Roam();
        HeaderTitle.Text = SongTitle.Text;
        HeaderArtist.Text = SongArtist.Text;
        Clock();
        Marker();
        if (_glyphPlaying != p.IsPlaying)
        {
            var first = _glyphPlaying is null;
            _glyphPlaying = p.IsPlaying;
            _playGlyph.Data = IslandGlyphs.Build(p.IsPlaying ? IslandGlyphs.Kind.Pause : IslandGlyphs.Kind.Play, 39);
            if (!first) Motion.Replaced(_playGlyph);
        }
        if (p.Following is { } follow)
        {
            QualityText.Text = "跟随" + follow.Name + (follow.Exact ? "" : " · 进度为估算");
            QualityBadge.Visibility = Visibility.Visible;
        }
        else if (p.Stream is { Level: not "dj" } st)
        {
            QualityText.Text = (st.Via.Length > 0 && st.Level != "bili" ? st.Via + " · " : "") + Quality.Label(st.Level) + (st.Type.Length == 0 ? "" : " · " + (st.Level == "bili" ? st.Type : st.Type.ToUpperInvariant())) + (st.Trial ? " · 试听" : "");
            QualityBadge.Visibility = Visibility.Visible;
        }
        else QualityBadge.Visibility = Visibility.Collapsed;
        if (App.Settings.Background == BackgroundStyle.Dynamic && _playing != (p.IsPlaying && IsOpen)) { _playing = p.IsPlaying && IsOpen; RefreshExtras(); }
        // Paused, the cover sits back a little, as on the phone (.appleBouncy).
        if (!_entering) CoverTo(Rest, Motion.Bouncy);
        if (song?.ArtworkUrl != _coverUrl)
        {
            _coverUrl = song?.ArtworkUrl;
            CoverImage.Source = Format.Cover(_coverUrl ?? "", 800);
            HeaderImage.Source = Format.Cover(_coverUrl ?? "", 120);
        }
        Moving(song, p.IsPlaying);
        if (Effective == PlayerLayout.Queue) ShowQueue();
        if (_wall)
        {
            // The queue stopped qualifying (a short list started): 专辑块 gives way to the page.
            if (!WallAllowed) OnWallLeave(this, EventArgs.Empty);
            else Wall.Now(song);
        }
        Wake();
    }

    // The moving cover (phone PlayerPage.motion): NetEase's looping video for the song, over the cover, while signed in.

    private LoopVideo? _movie;
    private string? _movieFor;

    private async void Moving(Song? song, bool playing)
    {
        var moving = playing && IsOpen;
        if (song?.Id == _movieFor)
        {
            if (_movie is not null) _movie.Playing = moving;
            return;
        }
        _movieFor = song?.Id;
        if (_movie is { } old)
        {
            _movie = null;
            old.Opacity = 0;
            Later(300, () => { old.Stop(); (old.Parent as Panel)?.Children.Remove(old); });
        }
        if (await LoopVideo.UrlAsync(song) is not { } url || _movieFor != song?.Id || Cover.Child is not Grid holder) return;
        _movie = new LoopVideo(url) { Playing = App.Playback.IsPlaying && IsOpen };
        holder.Children.Insert(holder.Children.IndexOf(CoverImage) + 1, _movie);
    }

    // 私人漫游 and 私人 DJ

    private readonly TextBlock _roamLabel = Ui.Text("", 13, Microsoft.UI.Text.FontWeights.SemiBold);
    private readonly MenuFlyout _roamMenu = new() { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft };

    private void BuildRoam()
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, Padding = new Thickness(14, 0, 12, 0), Height = 34, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        _roamLabel.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(_roamLabel);
        var chevron = Icons.Make("chevron-up", 10);
        chevron.Opacity = 0.7;
        chevron.RenderTransformOrigin = new global::Windows.Foundation.Point(0.5, 0.5);
        chevron.RenderTransform = new RotateTransform { Angle = 180 };
        chevron.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(chevron);
        var glass = Glass.Make(row, 17);
        ToolTipService.SetToolTip(glass, "漫游风格");
        FlyoutBase.SetAttachedFlyout(glass, _roamMenu);
        Ui.Pressable(glass, () =>
        {
            _roamMenu.Items.Clear();
            foreach (var m in GluSpot.Core.Library.RoamMode.Netease)
            {
                var item = new ToggleMenuFlyoutItem { Text = m.Label, IsChecked = m.Id == Roaming.Mode.Id };
                item.Click += (_, _) =>
                {
                    if (m.Id == Roaming.Mode.Id) return;
                    Roaming.Mode = m;
                    _ = Roaming.PlayAsync();
                };
                _roamMenu.Items.Add(item);
            }
            _idle.Stop();
            FlyoutBase.ShowAttachedFlyout(glass);
        });
        RoamSlot.Children.Add(glass);
        Roaming.Changed += () => DispatcherQueue.TryEnqueue(Roam);
    }

    private void Roam()
    {
        var on = App.Playback.Roaming;
        _roamLabel.Text = Roaming.Mode.Label;
        if ((RoamSlot.Visibility == Visibility.Visible) == on) return;
        RoamSlot.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        if (on) Motion.FadeIn(RoamSlot, 200);
        HitsChanged?.Invoke();
    }

    /// <summary>私人 DJ is talking: its face in the cover's place, speaking while the voice plays.</summary>
    private void Speaking(Song? song)
    {
        var speaking = GluSpot.Core.Library.Dj.IsVoice(song?.Id);
        var p = App.Playback;
        foreach (var face in new[] { CoverDj, HeaderDj })
        {
            face.Visibility = speaking ? Visibility.Visible : Visibility.Collapsed;
            if (!speaking) continue;
            face.Now = p.IsPlaying ? DjFace.Mood.Speaking : p.Stream is null ? DjFace.Mood.Preparing : DjFace.Mood.Idle;
            face.Accent = p.Tint ?? new GluSpot.Core.Colors.Rgb(1 / 3.0, 1 / 3.0, 1 / 3.0);
            face.Seed = song!.Id;
        }
        var shown = speaking ? Visibility.Collapsed : Visibility.Visible;
        CoverImage.Visibility = CoverOld.Visibility = HeaderImage.Visibility = shown;
        Cover.Background = speaking ? new SolidColorBrush(Microsoft.UI.Colors.Transparent) : (Brush)Application.Current.Resources["SubtleFillColorSecondaryBrush"];
        HeaderCover.Background = Cover.Background;
    }

    private void ShowQueue()
    {
        var q = App.Playback.Queue;
        var key = $"{q.Songs.Count}:{(q.Songs.Count > 0 ? q.Songs[0].Id : "")}";
        if (key != _queueShown)
        {
            _queueShown = key;
            QueueList.ItemsSource = q.Songs.ToList();
        }
        if (q.Index >= 0 && QueueList.SelectedIndex != q.Index)
        {
            QueueList.SelectedIndex = q.Index;
            QueueList.ScrollIntoView(QueueList.SelectedItem, ScrollIntoViewAlignment.Leading);
        }
    }

    private void OnQueueDoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (QueueList.SelectedIndex >= 0) _ = App.Playback.JumpAsync(QueueList.SelectedIndex);
    }

    /// <summary>The background, theme or lyric settings changed elsewhere (我的).</summary>
    public void Restyle()
    {
        Lyrics.ShowTranslation = App.Settings.ShowTranslation;
        RefreshExtras();
    }

    private void RefreshExtras()
    {
        var dark = ActualTheme == ElementTheme.Dark;
        var ink = dark ? Color.FromArgb(255, 255, 255, 255) : Color.FromArgb(255, 17, 17, 17);
        // 纯色: the cover's colour with the theme's black or white mixed in; no cover colour, the theme's base.
        // 随副歌变色 has its own share, at most 40 %, so both colours stay colours.
        var sea = App.Settings.Background == BackgroundStyle.SeaLevel;
        var mix = sea ? Math.Min(SeaColors.SeaMixMost, App.Settings.GetDouble(SettingKeys.SeaMix) ?? 0.4)
            : App.Settings.GetDouble(SettingKeys.SolidMix) ?? Tint.DefaultSolidMix;
        if (App.Settings.Background == BackgroundStyle.Dynamic) Sea.SetDynamic(App.Playback.Pool, dark, App.Playback.IsPlaying && IsOpen);
        else Sea.Set(App.Playback.Plan, App.Playback.Tint, sea, dark, mix);
        Lyrics.SetInk(ink);
        Marker();
        if (!_smoking && !ReferenceEquals(_sheet, App.Playback.Lyrics))
        {
            _sheet = App.Playback.Lyrics;
            Lyrics.SetLyrics(_sheet);
        }
        Lyrics.Waiting = !_smoking && App.Playback.LyricsLoading;
        Apply();
    }

    /// <summary>The sea marker on the seek bar: where the second colour has fully risen, in that colour (随副歌变色 only).</summary>
    private void Marker()
    {
        var dark = ActualTheme == ElementTheme.Dark;
        var mix = Math.Min(SeaColors.SeaMixMost, App.Settings.GetDouble(SettingKeys.SeaMix) ?? 0.4);
        var plan = App.Playback.Plan;
        var ms = App.Playback.Duration.TotalMilliseconds;
        double? at = App.Settings.Background == BackgroundStyle.SeaLevel && plan.ChangeEndMs is { } end && ms > 0 ? end / ms : null;
        SeekBar.SetMarker(at, Ink.Ui(plan.Pair(dark, mix).After));
    }

    // Clock

    private readonly GluSpot.Core.Playback.SmoothClock _smooth = new();
    private readonly System.Diagnostics.Stopwatch _steady = System.Diagnostics.Stopwatch.StartNew();
    private int _now = -1;

    private int Now() => (int)_smooth.Read(App.Playback.Position.TotalMilliseconds, _steady.Elapsed.TotalMilliseconds, App.Playback.IsPlaying);

    private void Tick()
    {
        _now = Now();
        var p = App.Playback;
        var pos = p.Position;
        var duration = p.Duration;
        if (duration > TimeSpan.Zero)
        {
            SeekBar.Fraction = Math.Clamp(pos / duration, 0, 1);
            Glow(SeekBar.Fraction);
            if (SeekBar.Fraction == Math.Clamp(pos / duration, 0, 1)) Times(pos, duration);
        }
        else if (p.Current is null)
        {
            // Nothing left (the player followed has closed): the bar does not keep its song's place.
            SeekBar.Fraction = 0;
            Glow(0);
            Times(TimeSpan.Zero, TimeSpan.Zero);
        }
        if (Effective == PlayerLayout.Lyrics) Lyrics.Tick();
        Sea.Tick();
    }

    // Idle chrome: five seconds after the pointer rests, while playing, the controls go; moving brings them back.

    private void OnPointerMoved(object sender, PointerRoutedEventArgs e) => Wake();

    private void Wake()
    {
        if (!IsOpen) return;
        ShowChrome(true);
        _idle.Stop();
        if (App.Playback.IsPlaying && !MoreMenu.IsOpen) _idle.Start();
    }

    /// <summary>The phone's idle page: the top bar goes up and the control card down as they fade (on the sheet's
    /// spring); coming back is quicker. 仅专辑封面's cover grows into the room they leave and moves to the middle.</summary>
    private void ShowChrome(bool shown)
    {
        if (shown == _chromeShown) return;
        _chromeShown = shown;
        var fade = TimeSpan.FromSeconds(shown ? 0.2 : 0.45);
        if (TopBar.OpacityTransition is { } t1) t1.Duration = fade;
        if (ControlCard.OpacityTransition is { } t2) t2.Duration = fade;
        TopBar.Opacity = shown ? 1 : 0;
        ControlCard.Opacity = shown ? 1 : 0;
        TopBar.IsHitTestVisible = shown;
        ControlCard.IsHitTestVisible = shown;
        var spring = shown ? Motion.Snappy : Motion.Sheet;
        Motion.To(TopBar, "Translation", new Vector3(0, shown ? 0 : -(float)TopBar.ActualHeight, 0), spring);
        Motion.To(ControlCard, "Translation", new Vector3(0, shown ? 0 : (float)(ControlCard.ActualHeight + ControlCard.Margin.Bottom), 0), spring);
        GlowLine.Opacity = shown ? 0 : 1;
        Grown(spring);
    }

    /// <summary>The cover's resting scale: smaller while paused; in 仅专辑封面 with the controls away, as large as the
    /// page then allows.</summary>
    private float Rest => (App.Playback.IsPlaying ? 1f : 0.92f) * (_chromeShown ? 1f : _grow);
    private float _grow = 1;
    private Vector3 _titleRest;

    private void Grown(Spring spring)
    {
        var w = Body.ActualWidth;
        var h = Body.ActualHeight;
        var side = Cover.ActualWidth;
        _grow = 1;
        var shift = 0.0;
        if (!_chromeShown && Effective == PlayerLayout.Cover && !_wall && w >= NarrowBelow && side > 0)
        {
            var room = Math.Min(w - 80, Math.Min(h * 0.64, 640 * _k));
            _grow = (float)Math.Max(1, room / side);
            // The column sat in the room above the card (its margin); without the card it centres in the whole page.
            shift = CoverColumn.Margin.Bottom / 2;
        }
        var d = side * (_grow - 1) / 2;
        Motion.To(Cover, "Translation", new Vector3(0, (float)shift, 0), spring);
        _titleRest = new Vector3(0, (float)(shift + d), 0);
        Motion.To(TitleBlock, "Translation", _titleRest, spring);
        CoverTo(Rest, spring);
    }

    private Border? _glowFill, _glowHalo;

    /// <summary>The idle line's played part (0–1).</summary>
    private void Glow(double fraction)
    {
        if (_glowFill is null)
        {
            var ink = Ink.Primary;
            GlowLine.Children.Add(new Border { Height = 3, CornerRadius = new CornerRadius(1.5), Background = ink, Opacity = 0.18, VerticalAlignment = VerticalAlignment.Center });
            _glowHalo = new Border { Height = 6, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
            GlowLine.Children.Add(_glowHalo);
            Shade.Under(_glowHalo, 3, 8, 0.75f, 0, ActualTheme == ElementTheme.Light ? Color.FromArgb(255, 0, 0, 0) : Color.FromArgb(255, 255, 255, 255));
            _glowFill = new Border { Height = 3, CornerRadius = new CornerRadius(1.5), Background = ink, Opacity = 0.95, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
            GlowLine.Children.Add(_glowFill);
        }
        var width = Math.Max(0, GlowLine.ActualWidth * fraction);
        _glowFill.Width = width;
        _glowHalo!.Width = width;
    }

    // Buttons


    private void OnTranslate(object sender, RoutedEventArgs e)
    {
        var on = !App.Settings.ShowTranslation;
        App.Settings.ShowTranslation = on;
        App.Settings.Save();
        Lyrics.ShowTranslation = on;
        SetTranslatePose(on, animate: true);
    }

    /// <summary>On and off are told by the pose: each change turns the mark half a turn clockwise.</summary>
    private void SetTranslatePose(bool on, bool animate)
    {
        ToolTipService.SetToolTip(TranslateButton, on ? "翻译：开" : "翻译：关");
        Mark.Set(on, animate);
    }

    private void OnMoreOpening(object sender, object e)
    {
        var song = App.Playback.Current;
        var liked = song is not null && App.Liked.Contains(song.Id);
        LikeItem.Text = liked ? "取消喜欢" : "喜欢";
        LikeItem.IsEnabled = song is not null && App.Account is not null && !GluSpot.Core.Library.Dj.IsVoice(song.Id);
        BackSolid.IsChecked = App.Settings.Background != BackgroundStyle.Dynamic;
        BackDynamic.IsChecked = App.Settings.Background == BackgroundStyle.Dynamic;
        SeaToggle.IsEnabled = App.Settings.Background != BackgroundStyle.Dynamic;
        SeaToggle.IsChecked = App.Settings.Background == BackgroundStyle.SeaLevel;
        ThemeSystem.IsChecked = App.Settings.Theme == ThemeMode.System;
        ThemeLight.IsChecked = App.Settings.Theme == ThemeMode.Light;
        ThemeDark.IsChecked = App.Settings.Theme == ThemeMode.Dark;
        _idle.Stop();
    }

    /// <summary>播放到: one panel for where the music plays, this computer's outputs and AirPlay speakers, alone or together.</summary>
    private void OnDevices(object sender, RoutedEventArgs e)
    {
        _idle.Stop();
        GroupPanel.Show(DeviceButton);
    }

    private void OnBackground(object sender, RoutedEventArgs e)
    {
        var dynamic = (string)((FrameworkElement)sender).Tag == "dynamic";
        if (dynamic) App.Settings.Background = BackgroundStyle.Dynamic;
        else if (App.Settings.Background == BackgroundStyle.Dynamic) App.Settings.Background = BackgroundStyle.SeaLevel;
        App.Settings.Save();
        RefreshExtras();
        App.Window?.Restyle();
    }

    /// <summary>随副歌变色 is its own switch on 纯色, as on the Mac.</summary>
    private void OnSeaToggle(object sender, RoutedEventArgs e)
    {
        App.Settings.Background = SeaToggle.IsChecked ? BackgroundStyle.SeaLevel : BackgroundStyle.SolidAlbum;
        App.Settings.Save();
        RefreshExtras();
        App.Window?.Restyle();
    }

    private async void OnLike(object sender, RoutedEventArgs e) => await App.ToggleLikeAsync();

    private void OnTheme(object sender, RoutedEventArgs e)
    {
        App.Settings.Theme = ((FrameworkElement)sender).Tag switch
        {
            "light" => ThemeMode.Light,
            "dark" => ThemeMode.Dark,
            _ => ThemeMode.System,
        };
        App.Settings.Save();
        App.ApplyTheme();
    }
}
