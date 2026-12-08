using GluSpot.Core.Colors;
using GluSpot.Core.Island;
using GluSpot.Core.Lyrics;
using GluSpot.Core.Net;
using GluSpot.Core.Settings;
using GluSpot.Windows.Island;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using System.Runtime.InteropServices;
using Windows.Graphics;
using Windows.UI;
using Point = global::Windows.Foundation.Point;

namespace GluSpot.App;

/// <summary>The 灵动岛 (island spec 6.53, MacIsland.swift): a borderless, see-through, always-on-top window laid
/// exactly over the island. Places: 吸顶 / 自由 / 状态栏 (MyFinder's bar or E2's virtual strip) / 任务栏
/// (plain Windows). A click opens or folds it; a click on the cover turns it into the window. Island and window
/// are one player: never both on screen.</summary>
public sealed partial class IslandWindow : Window
{
    private readonly DispatcherQueue _ui;
    private readonly DispatcherQueueTimer _tick;
    private readonly DesktopProbe _probe = new();
    private readonly FullscreenTracker _fullscreen = new();
    private DeskState? _desk;
    private DateTime _lookedAt = DateTime.MinValue, _sampledAt = DateTime.MinValue;
    private BarMaterial? _material;
    private IslandMeasure _measure = IslandMeasure.Default;
    private string _measureKey = "";
    private IslandPlacement _place = IslandPlacement.Top;
    private bool _hidden = true, _expanded, _hover;
    private RectInt32 _drawn;
    /// <summary>Shown even with the main window up (CI walk-through only).</summary>
    private bool _force;

    // Dragging: the cursor and island at the press, physical pixels.
    private bool _pressed, _dragging;
    private DateTime _pressedAt;
    private Native.POINT _grab;
    private Box _grabRect, _dragRect;
    private IslandPlacement _preview;

    // Visual tree: the shadow rings, then the island (glass, inner glow, face, compact and open content).
    // Alpha 1/255, not 0: an empty background is never drawn, and pixels XAML does not draw keep the window's
    // first white; drawing it (invisibly) lets the desktop through everywhere the island is not.
    private readonly Grid _root = new() { Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0)) };
    private readonly Grid _shadow = new() { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, IsHitTestVisible = false };
    private readonly IslandRipples _ripples = new();
    private string? _rippleSong;
    private readonly Grid _shell = new() { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
    /// <summary>While open, the folded island's area still takes the pointer (under the card): a click there folds it,
    /// as a click on the card's empty part does, so the click that opened it can close it from the same place.</summary>
    private readonly Border _foldZone = new()
    {
        HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
        Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0)), Visibility = Visibility.Collapsed,
    };
    /// <summary>The folded island's place on screen (pixels), kept while open.</summary>
    private Box _foldRect;
    private readonly Border _glass = new() { BorderThickness = new Thickness(1), IsHitTestVisible = false };
    private readonly Border _glow = new() { BorderThickness = new Thickness(3), IsHitTestVisible = false };
    private readonly Border _face = new();
    private readonly Grid _compact = new();
    private readonly IslandCover _cover = new();
    private readonly IslandLyric _line = new();
    private readonly TextBlock _trans = Text(11, FontWeights.SemiBold);
    private readonly Grid _open = new() { Opacity = 0, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
    private readonly IslandCover _openCover = new();
    private readonly TextBlock _title = Text(13, FontWeights.Bold);
    private readonly TextBlock _artist = Text(10, FontWeights.SemiBold);
    private readonly IslandKey _prev = new(IslandGlyphs.Kind.Previous, 24);
    private readonly IslandKey _play = new(IslandGlyphs.Kind.Play, 36);
    private readonly IslandKey _next = new(IslandGlyphs.Kind.Next, 24);
    private readonly TextBlock _rowPrev = Text(11, FontWeights.SemiBold);
    private readonly IslandLyric _rowLine = new();
    private readonly TextBlock _rowNext = Text(11, FontWeights.SemiBold);
    private Color _ink = Colors.White;
    private Color? _edge;
    private int _lineIndex = -2;

    // The outline's spring between folded and open (MacIsland.spring: response 0.34 s, damping 0.76).
    // It is stepped as a spring with a velocity, so a click mid-flight carries on from where and how fast the
    // outline is going (as SwiftUI does) instead of starting again from rest.
    private Box _shownRect, _from, _to, _vel;
    private DateTime _morphAt = DateTime.MinValue, _stepAt;
    private bool _morphWanted, _morphing, _framed, _dragRectShown;

    public IslandWindow()
    {
        _ui = DispatcherQueue.GetForCurrentThread();
        Title = "GluSpot 灵动岛";
        SystemBackdrop = new TransparentBackdrop();
        BuildTree();
        Content = _root;
        SetUpWindow();

        _tick = _ui.CreateTimer();
        _tick.Interval = TimeSpan.FromMilliseconds(16);
        _tick.Tick += (_, _) => Tick();
        _tick.Start();
        App.Playback.StateChanged += (_, _) => _ui.TryEnqueue(Refresh);
        App.Playback.ExtrasChanged += (_, _) => _ui.TryEnqueue(Refresh);
        _place = App.Settings.IslandPlacement;
    }

    // Window

    private nint Hwnd => Microsoft.UI.Win32Interop.GetWindowFromWindowId(AppWindow.Id);

    private void SetUpWindow()
    {
        Configure(this, WindowSetup.All);
        // WinUI may lay its content out again on any resize: keep it over the whole window.
        _root.SizeChanged += (_, _) => Native.FitContent(Hwnd);
        _root.Loaded += (_, _) => Native.FitContent(Hwnd);
    }

    /// <summary>The window chrome steps, as flags so the CI walk-through can compare them.</summary>
    [Flags]
    public enum WindowSetup
    {
        NoPresenterChrome = 1, TitleBarExtended = 2, Popup = 4, BlackErase = 8, DwmFrame = 16, NoDwmBorder = 32, NullErase = 64,
        All = 63,
    }

    public static void Configure(Window w, WindowSetup s)
    {
        var app = w.AppWindow;
        if (s.HasFlag(WindowSetup.NoPresenterChrome) && app.Presenter is OverlappedPresenter p)
        {
            p.SetBorderAndTitleBar(false, false);
            p.IsResizable = false;
            p.IsMaximizable = false;
            p.IsMinimizable = false;
            p.IsAlwaysOnTop = true;
        }
        app.IsShownInSwitchers = false;
        if (s.HasFlag(WindowSetup.TitleBarExtended))
        {
            w.ExtendsContentIntoTitleBar = true;
            var tb = app.TitleBar;
            tb.ExtendsContentIntoTitleBar = true;
            tb.IconShowOptions = IconShowOptions.HideIconAndSystemMenu;
            tb.BackgroundColor = Colors.Transparent;
            tb.InactiveBackgroundColor = Colors.Transparent;
            tb.ButtonBackgroundColor = Colors.Transparent;
            tb.ButtonInactiveBackgroundColor = Colors.Transparent;
            tb.ButtonHoverBackgroundColor = Colors.Transparent;
            tb.ButtonPressedBackgroundColor = Colors.Transparent;
            tb.ButtonForegroundColor = Colors.Transparent;
            tb.ButtonInactiveForegroundColor = Colors.Transparent;
        }
        var h = Microsoft.UI.Win32Interop.GetWindowFromWindowId(app.Id);
        // A tool window that never takes focus from the app the user is in.
        var ex = (long)Native.GetWindowLongPtr(h, Native.GWL_EXSTYLE);
        Native.SetWindowLongPtr(h, Native.GWL_EXSTYLE, (nint)(ex | Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE));
        if (s.HasFlag(WindowSetup.Popup))
        {
            // A bare popup: no caption, no sizing frame (which Windows draws as a light border).
            var style = (long)Native.GetWindowLongPtr(h, Native.GWL_STYLE);
            var visible = style & Native.WS_VISIBLE;
            Native.SetWindowLongPtr(h, Native.GWL_STYLE, (nint)(Native.WS_POPUP | Native.WS_CLIPCHILDREN | Native.WS_CLIPSIBLINGS | visible));
        }
        if (s.HasFlag(WindowSetup.NullErase)) Native.SetClassLongPtr(h, Native.GCLP_HBRBACKGROUND, 0);
        if (s.HasFlag(WindowSetup.BlackErase)) Native.SetClassLongPtr(h, Native.GCLP_HBRBACKGROUND, Native.GetStockObject(Native.BLACK_BRUSH));
        if (s.HasFlag(WindowSetup.DwmFrame))
        {
            var all = new Native.MARGINS { Left = -1, Right = -1, Top = -1, Bottom = -1 };
            Native.DwmExtendFrameIntoClientArea(h, ref all);
        }
        if (s.HasFlag(WindowSetup.NoDwmBorder))
        {
            int none = unchecked((int)0xFFFFFFFE), square = 1;
            Native.DwmSetWindowAttribute(h, 34, ref none, 4);
            Native.DwmSetWindowAttribute(h, 33, ref square, 4);
        }
        if (s.HasFlag(WindowSetup.Popup)) Native.RemoveFrame(h);
        Native.SetWindowPos(h, 0, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOZORDER | Native.SWP_NOACTIVATE | Native.SWP_FRAMECHANGED);
    }

    private static TextBlock Text(double size, global::Windows.UI.Text.FontWeight weight) => new()
    {
        FontSize = size,
        FontWeight = weight,
        TextTrimming = TextTrimming.CharacterEllipsis,
        TextWrapping = TextWrapping.NoWrap,
        IsHitTestVisible = false,
    };

    private void BuildTree()
    {
        // Compact: cover, then the line in the rest (the translation under it on top).
        _compact.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _compact.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1, Margin = new Thickness(10, 0, 0, 0) };
        _trans.HorizontalAlignment = HorizontalAlignment.Center;
        _trans.TextAlignment = TextAlignment.Center;
        words.Children.Add(_line);
        words.Children.Add(_trans);
        Grid.SetColumn(words, 1);
        _cover.VerticalAlignment = VerticalAlignment.Center;
        _compact.Children.Add(_cover);
        _compact.Children.Add(words);

        // Open (MacIslandView.expanded): cover 30 (corner 7), title 13 bold and artist 10 semibold 9 apart,
        // the transport at the right; under it the previous line, the sung line at 18 and the next line.
        _open.Padding = new Thickness(12, 11, 12, 0);
        var stack = new StackPanel();
        var head = new Grid { ColumnSpacing = 12 };
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _openCover.Size(30, 7);
        var names = new StackPanel { Spacing = 7, VerticalAlignment = VerticalAlignment.Center };
        names.Children.Add(_title);
        names.Children.Add(_artist);
        Grid.SetColumn(names, 1);
        var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 9 * 0.75, Margin = new Thickness(0, 0, 4, 0), VerticalAlignment = VerticalAlignment.Center };
        keys.Children.Add(_prev);
        keys.Children.Add(_play);
        keys.Children.Add(_next);
        Grid.SetColumn(keys, 2);
        // Previous and next light from the cover (the song's own change), play / pause from itself.
        _prev.Click += (_, _) => { _ = App.Playback.PreviousAsync(); AlbumLight(); };
        _play.Click += (_, _) => { App.Playback.TogglePause(); _ripples.Press(Centre(_play), IslandKey.Side); };
        _next.Click += (_, _) => { _ = App.Playback.NextAsync(); AlbumLight(); };
        var keyRow = new[] { _prev, _play, _next };
        foreach (var k in keyRow)
            k.Hovered += (who, on) =>
            {
                var i = Array.IndexOf(keyRow, who);
                for (var j = 0; j < keyRow.Length; j++)
                    keyRow[j].Push = !on || j == i ? 0 : (i < j ? 1 : -1) * Math.Min(12, Math.Max(3, IslandKey.Side * 0.18)) * 0.9;
            };
        head.Children.Add(_openCover);
        head.Children.Add(names);
        head.Children.Add(keys);
        var rows = new StackPanel { Spacing = 10, Margin = new Thickness(2, 8, 2, 0) };
        // Mac's rows: 11 pt lines about 13 tall, the sung line in a 24 tall frame.
        foreach (var r in new[] { _rowPrev, _rowNext })
        {
            r.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
            r.LineHeight = 13;
        }
        _title.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        _title.LineHeight = 16;
        _artist.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        _artist.LineHeight = 12;
        _rowPrev.HorizontalAlignment = HorizontalAlignment.Center;
        _rowNext.HorizontalAlignment = HorizontalAlignment.Center;
        _rowPrev.Opacity = 0.22;
        _rowNext.Opacity = 0.22;
        rows.Children.Add(_rowPrev);
        rows.Children.Add(_rowLine);
        rows.Children.Add(_rowNext);
        stack.Children.Add(head);
        stack.Children.Add(rows);
        _open.Children.Add(stack);

        _shell.Children.Add(_glass);
        // The inner glow sits under the face with the rim: like it, it shows only where the face fades out along
        // the bottom (win-sync-6.53 §1: left, right and top are the solid face).
        _shell.Children.Add(_glow);
        _shell.Children.Add(_face);
        _shell.Children.Add(_ripples);
        _shell.Children.Add(_compact);
        _shell.Children.Add(_open);
        _root.Children.Add(_foldZone);
        _root.Children.Add(_shadow);
        _root.Children.Add(_shell);
        _foldZone.PointerPressed += (_, e) => e.Handled = true;
        _foldZone.PointerReleased += (_, e) => { e.Handled = true; if (_expanded && !_dragging) Toggle(); };

        _shell.PointerPressed += OnPressed;
        _shell.PointerReleased += OnReleased;
        _shell.PointerEntered += (_, _) => { _hover = true; Paint(); };
        _shell.PointerExited += (_, _) => { _hover = false; Paint(); };
        _shell.RightTapped += OnRightTapped;
    }

    // State

    /// <summary>The main window is on screen (not minimised or hidden): then the island stays away.</summary>
    private static bool MainShown =>
        App.Window is { } w && w.AppWindow.IsVisible && (w.AppWindow.Presenter as OverlappedPresenter)?.State != OverlappedPresenterState.Minimized;

    private double Scale => _desk?.Desk.Scale ?? 1;

    /// <summary>A made-up song for the CI walk-through's screenshots (no account there).</summary>
    private sealed record DemoSong(Song Song, LyricSheet Sheet, Rgb Tint, int AtMs);
    private DemoSong? _demo;

    private Song? Song => _demo?.Song ?? App.Playback.Current;
    private LyricSheet Sheet => _demo?.Sheet ?? App.Playback.Lyrics;

    private IslandSettings Stored => new()
    {
        FreeX = App.Settings.GetDouble(SettingKeys.IslandFreeX),
        FreeY = App.Settings.GetDouble(SettingKeys.IslandFreeY),
        FinderRatio = App.Settings.FinderBarCenter,
        TaskbarRatio = App.Settings.GetDouble(SettingKeys.IslandTaskbarCenter) ?? 0.5,
        TopCenterRatio = App.Settings.GetDouble(SettingKeys.IslandTopCenter),
    };

    private static bool IsBar(IslandPlacement p) => p is IslandPlacement.Finder or IslandPlacement.Tasker or IslandPlacement.Stick;

    /// <summary>The bar lets the desktop through: the user's saved choice, else the detection.</summary>
    public bool ClearBar => App.Settings.Contains(SettingKeys.IslandClearBar)
        ? App.Settings.GetBool(SettingKeys.IslandClearBar, false)
        : _material?.Kind == BarTransparency.Clear;

    /// <summary>What the detection suggests, for the settings page.</summary>
    public BarTransparency? Detected => _material?.Kind;

    public static IslandWindow? Instance { get; private set; }

    public static void Start()
    {
        Instance ??= new IslandWindow();
        Instance.Refresh();
    }

    /// <summary>Song, lyrics or colours changed: measure again and repaint.</summary>
    public void Refresh()
    {
        var p = App.Playback;
        var song = Song;
        var key = $"{song?.Id}#{Sheet.Lines.Count}#{App.Settings.ShowTranslation}";
        if (key != _measureKey)
        {
            _measureKey = key;
            _measure = IslandMeasure.Of(song, Sheet, App.Settings.ShowTranslation);
            _lineIndex = -2;
        }
        // A song change lights from the cover (once with the previous / next press that brought it).
        if (song?.Id != _rippleSong)
        {
            if (_rippleSong is not null && song is not null && !_hidden) AlbumLight();
            _rippleSong = song?.Id;
        }
        _cover.SetCover(song?.ArtworkUrl ?? "");
        _openCover.SetCover(song?.ArtworkUrl ?? "");
        _title.Text = song?.Title ?? "";
        _artist.Text = song?.Artist ?? "";
        var kind = p.IsPlaying ? IslandGlyphs.Kind.Pause : IslandGlyphs.Kind.Play;
        if (_play.Kind != kind) _play.SetKind(kind);
        Layout();
    }

    private Point Centre(FrameworkElement e)
    {
        try { return e.TransformToVisual(_shell).TransformPoint(new Point(e.ActualWidth / 2, e.ActualHeight / 2)); }
        catch (ArgumentException) { return new Point(_shell.ActualWidth / 2, _shell.ActualHeight / 2); }
    }

    private void AlbumLight() => _ripples.Album(Centre(_expanded ? _openCover : _cover));

    /// <summary>The place the user chose, from the menu or settings.</summary>
    public void SetPlace(IslandPlacement place)
    {
        App.Settings.IslandPlacement = place;
        App.Settings.Save();
        _fullscreen.ManualChange();
        // From where it is drawn (or was dropped) to its new place on the outline's spring, not a jump.
        _morphWanted = _place != place || _dragRectShown;
        _dragRectShown = false;
        _place = place;
        _expanded = false;
        Layout();
    }

    private void Tick()
    {
        var now = DateTime.UtcNow;
        if (now - _lookedAt > TimeSpan.FromMilliseconds(250) || _desk is null)
        {
            _lookedAt = now;
            try { Look(); } catch (Exception e) { CrashLog.Write("island-probe", e); }
        }
        if (_hidden) return;
        FollowPress();
        UpdateLyric();
        Layout();
        _cover.Tick();
        _openCover.Tick();
        _prev.Tick();
        _play.Tick();
        _next.Tick();
        _ripples.Tick(_shell.ActualWidth, _shell.ActualHeight);
        if (IsBar(_place) && now - _sampledAt > TimeSpan.FromMilliseconds(400) && !_dragging)
        {
            _sampledAt = now;
            var bar = _place == IslandPlacement.Finder ? _desk?.Desk.StatusStrip : _desk?.Desk.Taskbar;
            if (bar is { } b)
            {
                var m = ScreenSampler.Sample(b, _shownRect, _place == IslandPlacement.Finder);
                if (m is not null && m != _material) { _material = m; Paint(); }
            }
        }
    }

    /// <summary>Reads the desktop and settles where the island is (§ 4: full screen; § 5: bars that hide).</summary>
    private void Look()
    {
        _desk = _probe.Look(App.Window is { } w ? Microsoft.UI.Win32Interop.GetWindowFromWindowId(w.AppWindow.Id) : Hwnd);
        var env = _desk.Desk.Env;
        var stored = PlacementRules.Canonical(App.Settings.IslandPlacement, env);
        var follow = App.Settings.HideWithBar;
        var restore = _fullscreen.Update(_desk.Fullscreen, () => new PlacementSnapshot(stored, 0, 0, 0, 0));
        if (restore is not null) stored = PlacementRules.Canonical(restore.Mode, env);
        var suppressed = false;
        var place = stored;
        if (_desk.Fullscreen)
        {
            var ownerHidden = env == HostEnv.Native ? _desk.TaskbarHidden || _desk.Desk.Taskbar is null : _desk.FinderBarHidden;
            (place, suppressed, _) = PlacementRules.Fullscreen(env, ownerHidden, follow);
        }
        else if (place == IslandPlacement.Finder && env == HostEnv.DockFinder && _desk.FinderBarHidden)
        {
            if (follow) suppressed = true; else place = IslandPlacement.Top;
        }
        else if (place == IslandPlacement.Tasker && _desk.TaskbarHidden)
        {
            if (follow) suppressed = true; else place = IslandPlacement.Top;
        }
        if (!_dragging && _place != place) { _place = place; _morphWanted = true; }
        var hide = suppressed || (!_force && (!App.Settings.IslandEnabled || App.Playback.Current is null || MainShown));
        if (hide != _hidden)
        {
            _hidden = hide;
            if (hide)
            {
                // Hidden means gone: the bar's wake strip under it must reach Explorer / MyFinder.
                _expanded = false;
                AppWindow.Hide();
                _drawn = default;
            }
            else
            {
                _drawn = default;
                _hitArea = default;
                Refresh();
                AppWindow.Show(false);
                Native.SetWindowPos(Hwnd, Native.HWND_TOPMOST, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
            }
        }
    }

    // Layout

    /// <summary>Advances the outline <paramref name="dt"/> seconds on MacIsland.spring (response 0.34 s, damping 0.76)
    /// toward <paramref name="to"/>; true once it has come to rest there.</summary>
    private static bool Step(ref Box x, ref Box v, Box to, double dt)
    {
        const double zeta = 0.76;
        const double w = 2 * Math.PI / 0.34;
        double[] p = [x.Left, x.Top, x.Right, x.Bottom], s = [v.Left, v.Top, v.Right, v.Bottom], g = [to.Left, to.Top, to.Right, to.Bottom];
        var steps = Math.Max(1, (int)Math.Ceiling(dt * 240));
        var h = dt / steps;
        var rest = true;
        for (var i = 0; i < 4; i++)
        {
            for (var n = 0; n < steps; n++)
            {
                var a = -w * w * (p[i] - g[i]) - 2 * zeta * w * s[i];
                s[i] += a * h;
                p[i] += s[i] * h;
            }
            if (Math.Abs(p[i] - g[i]) > 0.3 || Math.Abs(s[i]) > 6) rest = false;
        }
        x = new Box(p[0], p[1], p[2], p[3]);
        v = new Box(s[0], s[1], s[2], s[3]);
        return rest;
    }

    /// <summary>Per frame while the outline moves, in step with the screen.</summary>
    private void OnMorphFrame(object? sender, object e)
    {
        if (_dragging && !_hidden) FollowPress();
        if ((_morphing || _dragging) && !_hidden) Layout();
        if (!(_morphing || _dragging) || _hidden)
        {
            Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= OnMorphFrame;
            _framed = false;
        }
    }

    /// <summary>Room for the shadow around a floating island; none at the screen edge or bare in a bar.</summary>
    private double ShadowMargin(IslandPlacement place) =>
        place == IslandPlacement.Top || (IsBar(place) && !_expanded) || App.Settings.IslandAppearance == IslandAppearance.Solid && place == IslandPlacement.Top
            ? 0 : Math.Ceiling(12 * Scale);

    private void Layout()
    {
        if (_hidden || _desk is null) return;
        var d = _desk.Desk;
        var place = _dragging ? _preview : _place;
        // While carried it follows the pointer, except over the top island's place, where it is held in the middle (as on the Mac).
        var compact = _dragging && place != IslandPlacement.Top ? _dragRect : IslandGeometry.Compact(place, d, _measure, Stored);
        if (!_dragging)
        {
            // Follow a bar that slides 1:1 (§ 5.1): the live rectangle against the resting one.
            var (finder, taskbar) = _probe.Live();
            if (place == IslandPlacement.Finder && finder is { } f && d.FinderBar is { } fr) compact = compact.Offset(0, f.Top - fr.Top);
            if (place == IslandPlacement.Tasker && taskbar is { } lt && d.Taskbar is { } tr) compact = compact.Offset(0, lt.Top - tr.Top);
            if (_expanded && Math.Abs(compact.Top - IslandGeometry.Compact(place, d, _measure, Stored).Top) > 2) _expanded = false;
        }
        var open = IslandGeometry.Open(place, compact, d, _measure);
        var target = _expanded ? open : compact;

        // A click springs the outline from where it is drawn to the new shape.
        var now = DateTime.UtcNow;
        if (_morphWanted)
        {
            _morphWanted = false;
            _from = _shownRect.Width > 0 ? _shownRect : target;
            if (!_morphing) _vel = default;
            _morphAt = _stepAt = now;
            _morphing = _shownRect.Width > 0;
        }
        var t = (now - _morphAt).TotalSeconds;
        var morphing = _morphing && !_dragging;
        Box shown;
        if (morphing)
        {
            _to = target;
            shown = _shownRect;
            var rested = Step(ref shown, ref _vel, target, Math.Min(0.05, (now - _stepAt).TotalSeconds));
            _stepAt = now;
            if (rested)
            {
                morphing = _morphing = false;
                shown = target;
                _vel = default;
            }
            else if (!_framed)
            {
                _framed = true;
                Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += OnMorphFrame;
            }
        }
        else
        {
            _morphing = false;
            _vel = default;
            shown = target;
        }
        _shownRect = shown;

        var m = ShadowMargin(place);
        var span = morphing ? _from.Union(_to) : shown;
        // Between places far apart (top ↔ a bar) the span outgrows the window: the window then follows the outline.
        var room = FixedSize();
        if (morphing && (span.Width + 2 * ShadowMargin(place) > room.Width || span.Height + 2 * ShadowMargin(place) > room.Height)) span = shown;
        if (_expanded) span = span.Union(compact);
        var rect = Place(span.Inflate(m), d.Screen);
        if (rect.X != _drawn.X || rect.Y != _drawn.Y || rect.Width != _drawn.Width || rect.Height != _drawn.Height)
        {
            // A new size (another monitor's scale) is only see-through once shown again at it.
            var resized = _drawn.Width != 0 && (rect.Width != _drawn.Width || rect.Height != _drawn.Height);
            _drawn = rect;
            if (resized) AppWindow.Hide();
            AppWindow.MoveAndResize(rect);
            Native.FitContent(Hwnd);
            if (resized) AppWindow.Show(false);
        }
        // Only the island (with its shadow room) takes the pointer; the rest of the window lets clicks through.
        // While the outline springs the clickable area is the whole span it moves in: a new window region every
        // frame made Windows redraw the whole window each time and the morph stutter.
        var hit = morphing ? span.Inflate(m) : shown.Inflate(m);
        if (_expanded && !morphing) hit = hit.Union(compact);
        _foldRect = compact;
        SetHitArea(hit, rect);
        var k = _root.XamlRoot?.RasterizationScale ?? Scale;
        if (Math.Abs(target.Height / k - _faceH) > 0.5)
        {
            _faceH = target.Height / k;
            Paint();
        }
        double x = (shown.Left - rect.X) / k, y = (shown.Top - rect.Y) / k, w = shown.Width / k, h = shown.Height / k;
        _shell.Margin = new Thickness(x, y, 0, 0);
        _shadow.Margin = _shell.Margin;
        _foldZone.Visibility = _expanded ? Visibility.Visible : Visibility.Collapsed;
        _foldZone.Margin = new Thickness((compact.Left - rect.X) / k, (compact.Top - rect.Y) / k, 0, 0);
        _foldZone.Width = Math.Max(1, compact.Width / k);
        _foldZone.Height = Math.Max(1, compact.Height / k);
        _shell.Width = Math.Max(1, w);
        _shell.Height = Math.Max(1, h);
        _shell.Clip = new RectangleGeometry { Rect = new global::Windows.Foundation.Rect(0, 0, Math.Max(1, w), Math.Max(1, h)) };

        // Folded and open content cross-fade while the outline springs; the open card is laid out at its full
        // size at once and held inside the outline.
        var openness = morphing ? (_expanded ? Math.Clamp((t - 0.06) / 0.25, 0, 1) : 1 - Math.Clamp(t / 0.18, 0, 1)) : _expanded ? 1 : 0;
        _open.Opacity = openness;
        _compact.Opacity = 1 - Math.Clamp(openness * 1.6, 0, 1);
        _open.IsHitTestVisible = _expanded;
        _compact.Visibility = openness >= 1 ? Visibility.Collapsed : Visibility.Visible;
        _open.Visibility = openness <= 0 ? Visibility.Collapsed : Visibility.Visible;
        _open.Width = open.Width / k;
        _open.Height = open.Height / k;
        _compact.Width = compact.Width / k;
        _compact.Height = compact.Height / k;
        _compact.HorizontalAlignment = HorizontalAlignment.Left;
        _compact.VerticalAlignment = VerticalAlignment.Top;
        Shape(place, compact.Height / k, w, h, m > 0 ? m / k : 0);
    }

    /// <summary>The window never changes size: Windows keeps only the area it was shown at see-through, so a
    /// window that grew showed white. It is as big as the largest island needs and moves to hold it.</summary>
    private SizeInt32 FixedSize()
    {
        var k = Scale;
        return new SizeInt32((int)Math.Ceiling((705 + 40) * k), (int)Math.Ceiling((IslandGeometry.OpenHeight + 80) * k));
    }

    private RectInt32 Place(Box need, Box screen)
    {
        var size = FixedSize();
        double w = size.Width, h = size.Height;
        var x = Math.Clamp(need.CenterX - w / 2, screen.Left, Math.Max(screen.Left, screen.Right - w));
        var y = Math.Clamp(need.Top, screen.Top, Math.Max(screen.Top, screen.Bottom - h));
        if (need.Bottom > y + h) y = Math.Max(screen.Top, need.Bottom - h);
        return new RectInt32((int)Math.Floor(x), (int)Math.Floor(y), size.Width, size.Height);
    }

    private Box _hitArea;
    private double _faceH = 36;

    private void SetHitArea(Box area, RectInt32 window)
    {
        var local = new Box(Math.Floor(area.Left - window.X), Math.Floor(area.Top - window.Y), Math.Ceiling(area.Right - window.X), Math.Ceiling(area.Bottom - window.Y));
        if (local == _hitArea) return;
        _hitArea = local;
        var rgn = Native.CreateRectRgn((int)local.Left, (int)local.Top, (int)local.Right, (int)local.Bottom);
        Native.SetWindowRgn(Hwnd, rgn, true);
    }

    private IslandPlacement _shapedPlace = (IslandPlacement)(-1);
    private bool _shapedOpen;
    private double _shapedHeight;

    /// <summary>Corners, shadow, the compact layout and the face, as the outline changes.</summary>
    private void Shape(IslandPlacement place, double compactH, double w, double h, double margin)
    {
        // Corners follow the outline's height while it springs (a capsule opens into the card).
        var openish = h > compactH + 8;
        var (top, bottom) = IslandGeometry.Corners(place, openish, h);
        if (!openish && place == IslandPlacement.Free) top = bottom = h / 2;
        var c = new CornerRadius(top, top, bottom, bottom);
        _glass.CornerRadius = c;
        _glow.CornerRadius = c;
        _face.CornerRadius = c;
        Shadow(margin, w, h, c);
        if (place == _shapedPlace && _expanded == _shapedOpen && Math.Abs(compactH - _shapedHeight) < 0.5) return;
        _shapedPlace = place;
        _shapedOpen = _expanded;
        _shapedHeight = compactH;
        // Cover inset 4 (6 when free); in a bar the cover is the bar's height less 8 at 6 from the end.
        var inset = place == IslandPlacement.Free ? 6 : 4;
        var both = place == IslandPlacement.Top && _measure.Translated;
        var bar = IsBar(place);
        var side = bar ? compactH - 8 : Math.Max(8, (both ? compactH - 15 : compactH) - inset * 2);
        _cover.Size(side, bar ? 4 : Math.Min(5, side / 5));
        _cover.Margin = new Thickness(bar ? 6 : inset, 0, 0, 0);
        ((FrameworkElement)_line.Parent).Margin = new Thickness(bar ? 8 : 10, 0, bar ? 6 : 10, 0);
        _line.Centered = !bar;
        _trans.Visibility = both ? Visibility.Visible : Visibility.Collapsed;
        Paint();
    }

    private double _shadowW, _shadowH, _shadowM = -1;
    private CornerRadius _shadowC;

    /// <summary>A soft shadow (Mac: black 16 %, radius 10, 3 down) as rings outside the outline only, so the
    /// glass inside is never darkened.</summary>
    private void Shadow(double margin, double w, double h, CornerRadius c)
    {
        _shadow.Margin = _shell.Margin;
        if (Math.Abs(w - _shadowW) < 0.5 && Math.Abs(h - _shadowH) < 0.5 && margin == _shadowM && c == _shadowC) return;
        _shadowW = w;
        _shadowH = h;
        _shadowC = c;
        _shadow.Width = w;
        _shadow.Height = h;
        // The rings are made once and only reshaped while the outline springs (they size with _shadow).
        const int rings = 10;
        if ((margin > 0) != (_shadowM > 0) || _shadow.Children.Count != (margin > 0 ? rings : 0))
        {
            _shadow.Children.Clear();
            if (margin > 0)
                for (var i = 1; i <= rings; i++)
                {
                    var a = 0.16 * 255 * Math.Exp(-(i - 1) * 0.38) * 0.42;
                    _shadow.Children.Add(new Border
                    {
                        Margin = new Thickness(-i, -i + 3, -i, -i - 3),
                        BorderThickness = new Thickness(1),
                        BorderBrush = new SolidColorBrush(Color.FromArgb((byte)Math.Round(a), 0, 0, 0)),
                        IsHitTestVisible = false,
                    });
                }
        }
        _shadowM = margin;
        for (var i = 1; i <= _shadow.Children.Count; i++)
            ((Border)_shadow.Children[i - 1]).CornerRadius = new CornerRadius(c.TopLeft + i, c.TopRight + i, c.BottomRight + i, c.BottomLeft + i);
    }

    // Look

    private bool Dark => App.Settings.Theme switch
    {
        ThemeMode.Dark => true,
        ThemeMode.Light => false,
        _ => Application.Current.RequestedTheme == ApplicationTheme.Dark,
    };

    /// <summary>The theme colour: 颜色一, turning to 颜色二 with 随副歌变色 (the player page's rule); null without a cover.</summary>
    private Rgb? Field()
    {
        var p = App.Playback;
        if (_demo is { } demo) return Tint.SolidSurface(demo.Tint, Dark, Tint.DefaultSolidMix);
        if (p.Tint is not { } tint) return null;
        var dark = Dark;
        if (App.Settings.Background == BackgroundStyle.SeaLevel && p.Plan.First is not null)
        {
            var mix = Math.Min(SeaColors.SeaMixMost, App.Settings.GetDouble(SettingKeys.SeaMix) ?? 0.4);
            var (before, after) = p.Plan.Pair(dark, mix);
            return before.Mixed(after, p.Plan.Covered((int)p.Position.TotalMilliseconds));
        }
        return Tint.SolidSurface(tint, dark, App.Settings.GetDouble(SettingKeys.SolidMix) ?? Tint.DefaultSolidMix);
    }

    private static Color Ui(Rgb c, double a = 1)
    {
        var (r, g, b) = c.Bytes;
        return Color.FromArgb((byte)Math.Round(Math.Clamp(a, 0, 1) * 255), r, g, b);
    }

    private static Rgb InkFor(Rgb c) => Rgb.Contrast(c, Rgb.White) >= Rgb.Contrast(c, Rgb.Black) ? Rgb.White : new Rgb(0.04, 0.04, 0.04);

    /// <summary>玻璃: clear glass with the face holding the middle and fading out only along the bottom edge.
    /// 纯色: the whole island in the theme colour (black without one). On top: square corners, black at the
    /// screen edge (glass with the 灵动 theme keeps the notch's black; 纯色 runs a hairline into the colour).</summary>
    private void Paint()
    {
        var place = _dragging ? _preview : _place;
        var solid = App.Settings.IslandAppearance == IslandAppearance.Solid;
        var solidFamily = App.Settings.Background != BackgroundStyle.Dynamic;
        var atTop = place == IslandPlacement.Top;
        var blackTop = atTop && !solidFamily && !solid;
        var flaredTop = atTop && (solidFamily || solid);
        var field = blackTop ? null : Field();
        Rgb face = blackTop ? Rgb.Black : field ?? (Dark || solid ? Rgb.Black : new Rgb(0.957, 0.957, 0.957));
        var ink = blackTop ? Rgb.White : InkFor(face);
        // The face's fade is laid out for the shape the outline is heading to, not the frame it is in now.
        var h = Math.Max(1, _faceH);
        var open = _expanded;
        var fade = open ? 15 : 12;
        Rgb? edge = face;

        if (IsBar(place) && !open)
        {
            // In a bar: no face; cover and line in the bar's ink; clear glass only under the pointer,
            // fainter over a clear bar so it never reads as a grey brick (§ 6.2.4).
            var barColor = _material is { } bm ? new Rgb(bm.R / 255.0, bm.G / 255.0, bm.B / 255.0) : Rgb.Black;
            ink = InkFor(barColor);
            edge = null;
            _face.Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0));
            var hover = _hover || _dragging;
            _glass.Visibility = hover ? Visibility.Visible : Visibility.Collapsed;
            _glow.Visibility = _glass.Visibility;
            GlassLook(atTop: false, strength: ClearBar ? 0.6 : 1);
        }
        else if (IsBar(place) && _material is { } m && !ClearBar)
        {
            // The card out of a solid or translucent bar takes the bar's colour.
            var c = new Rgb(m.R / 255.0, m.G / 255.0, m.B / 255.0);
            _glass.Visibility = Visibility.Visible;
            _glow.Visibility = Visibility.Visible;
            GlassLook(atTop: false, strength: 1);
            _face.Background = new SolidColorBrush(Ui(c, Math.Max(0.85, m.Alpha)));
            ink = InkFor(c);
            edge = c;
        }
        else if (solid)
        {
            _glass.Visibility = Visibility.Collapsed;
            _glow.Visibility = Visibility.Collapsed;
            _face.Background = flaredTop ? Hairline(face, h) : new SolidColorBrush(Ui(face));
        }
        else
        {
            _glass.Visibility = Visibility.Visible;
            _glow.Visibility = Visibility.Visible;
            GlassLook(atTop, strength: 1);
            _face.Background = flaredTop ? Hairline(face, h, fadeBottom: fade) : BottomFade(face, h, fade);
        }

        var inkColor = Ui(ink, ink == Rgb.White ? 1 : 0.96);
        _ink = inkColor;
        _edge = edge is { } e ? Ui(e) : null;
        var inkBrush = new SolidColorBrush(inkColor);
        _ripples.Light = (inkColor.R + inkColor.G + inkColor.B) / 3.0 < 128;
        _trans.Foreground = new SolidColorBrush(Color.FromArgb((byte)(0.62 * 255), inkColor.R, inkColor.G, inkColor.B));
        _title.Foreground = inkBrush;
        _artist.Foreground = new SolidColorBrush(Color.FromArgb((byte)(0.55 * 255), inkColor.R, inkColor.G, inkColor.B));
        _rowPrev.Foreground = inkBrush;
        _rowNext.Foreground = inkBrush;
        _prev.SetInk(inkColor);
        _play.SetInk(inkColor);
        _next.SetInk(inkColor);
        _lineIndex = -2;
    }

    /// <summary>The clear glass (MacClearGlass): a faint sheen, a soft inner glow and a 1 px rim lit from above
    /// (dim at a screen edge).</summary>
    private void GlassLook(bool atTop, double strength)
    {
        byte A(double a) => (byte)Math.Round(Math.Clamp(a * strength, 0, 1) * 255);
        var sheen = new LinearGradientBrush { StartPoint = new global::Windows.Foundation.Point(0, 0), EndPoint = new global::Windows.Foundation.Point(0, 1) };
        sheen.GradientStops.Add(new GradientStop { Color = Color.FromArgb(A(0.10), 255, 255, 255), Offset = 0 });
        sheen.GradientStops.Add(new GradientStop { Color = Color.FromArgb(A(0.03), 255, 255, 255), Offset = 0.5 });
        sheen.GradientStops.Add(new GradientStop { Color = Color.FromArgb(A(0.07), 255, 255, 255), Offset = 1 });
        var rim = new LinearGradientBrush { StartPoint = new global::Windows.Foundation.Point(0, 0), EndPoint = new global::Windows.Foundation.Point(0, 1) };
        rim.GradientStops.Add(new GradientStop { Color = Color.FromArgb(A(atTop ? 0.15 : 0.8), 255, 255, 255), Offset = 0 });
        rim.GradientStops.Add(new GradientStop { Color = Color.FromArgb(A(0.18), 255, 255, 255), Offset = 0.5 });
        rim.GradientStops.Add(new GradientStop { Color = Color.FromArgb(A(0.5), 255, 255, 255), Offset = 1 });
        _glass.Background = sheen;
        _glass.BorderBrush = rim;
        // The inner glow: a 6 px white 22 % stroke blurred by 4, inside the outline; drawn as a soft 3 px band.
        var glow = new LinearGradientBrush { StartPoint = new global::Windows.Foundation.Point(0, 0), EndPoint = new global::Windows.Foundation.Point(0, 1) };
        glow.GradientStops.Add(new GradientStop { Color = Color.FromArgb(A(atTop ? 0.04 : 0.12), 255, 255, 255), Offset = 0 });
        glow.GradientStops.Add(new GradientStop { Color = Color.FromArgb(A(0.07), 255, 255, 255), Offset = 1 });
        _glow.BorderBrush = glow;
    }

    /// <summary>The face over the glass (Mac's mask: the shape inset 0.6 × fade from the bottom, blurred by
    /// 0.55 × fade): solid to the lip, then easing into clear glass along the bottom edge only.</summary>
    private static LinearGradientBrush BottomFade(Rgb face, double h, double fade)
    {
        // A Gaussian edge, as SwiftUI's blur draws it: the mask's edge sits 0.6 × fade above the bottom and is blurred
        // by 0.55 × fade, so the face is whole until about three sigma above that edge and fades out past it.
        var edge = h - fade * 0.6;
        var sigma = fade * 0.55;
        var b = new LinearGradientBrush { StartPoint = new global::Windows.Foundation.Point(0, 0), EndPoint = new global::Windows.Foundation.Point(0, 1) };
        b.GradientStops.Add(new GradientStop { Color = Ui(face), Offset = 0 });
        for (var k = 0; k <= 10; k++)
        {
            var y = edge - 2.6 * sigma + k * (h - (edge - 2.6 * sigma)) / 10;
            if (y <= 0) continue;
            var a = 0.5 * Erfc((y - edge) / (sigma * Math.Sqrt(2)));
            b.GradientStops.Add(new GradientStop { Color = Ui(face, a), Offset = Math.Clamp(y / h, 0, 1) });
        }
        return b;
    }

    /// <summary>The complementary error function (Abramowitz and Stegun 7.1.26), enough for a soft edge.</summary>
    private static double Erfc(double x)
    {
        var z = Math.Abs(x);
        var t = 1 / (1 + 0.3275911 * z);
        var erf = 1 - ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * Math.Exp(-z * z);
        return x >= 0 ? 1 - erf : 1 + erf;
    }

    /// <summary>A hairline of black at the screen edge (min(0.04, 1.5 / h)), the colour from a tenth down.</summary>
    private static LinearGradientBrush Hairline(Rgb face, double h, double fadeBottom = 0)
    {
        var hair = Math.Min(0.04, 1.5 / Math.Max(1, h));
        var b = new LinearGradientBrush { StartPoint = new global::Windows.Foundation.Point(0, 0), EndPoint = new global::Windows.Foundation.Point(0, 1) };
        b.GradientStops.Add(new GradientStop { Color = Ui(Rgb.Black), Offset = 0 });
        b.GradientStops.Add(new GradientStop { Color = Ui(Rgb.Black), Offset = hair });
        b.GradientStops.Add(new GradientStop { Color = Ui(face), Offset = 0.1 });
        if (fadeBottom > 0)
        {
            // The same Gaussian edge as BottomFade, below the black line.
            foreach (var stop in BottomFade(face, h, fadeBottom).GradientStops.Skip(1).Where(g => g.Offset > 0.1).ToList())
                b.GradientStops.Add(new GradientStop { Color = stop.Color, Offset = stop.Offset });
        }
        else b.GradientStops.Add(new GradientStop { Color = Ui(face), Offset = 1 });
        return b;
    }

    // Lyrics

    private void UpdateLyric()
    {
        var p = App.Playback;
        var lines = Sheet.Lines;
        var pos = _demo is { } demo ? demo.AtMs : (int)p.Position.TotalMilliseconds;
        var i = Sheet.IndexAt(pos + Reading.LeadMs);
        var place = _dragging ? _preview : _place;
        var bar = IsBar(place) && !_expanded;
        if (i != _lineIndex)
        {
            _lineIndex = i;
            string At(int k) => k >= 0 && k < lines.Count ? lines[k].Text : " ";
            var line = i >= 0 && i < lines.Count ? lines[i] : null;
            var fallback = Song?.Title ?? "";
            _line.Set(line, fallback, bar ? 13 : 15, _ink, bar ? null : _edge);
            _trans.Text = line?.Translation ?? "";
            _rowPrev.Text = i > 0 ? At(i - 1) : " ";
            _rowNext.Text = At(i + 1);
            _rowLine.Set(line, fallback, 18, _ink, _edge);
            _rowLine.Height = 24;
        }
        _line.Tick(pos);
        if (_expanded) _rowLine.Tick(pos);
        if (_demo is null && Field() is not null && App.Settings.Background == BackgroundStyle.SeaLevel && App.Playback.Plan.ChangeEndMs is { } end && Math.Abs(pos - end) < 2500) Paint();
    }

    // Pointer: click opens / folds, the cover becomes the window, dragging moves between places.

    private void OnPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(_shell).Properties.IsLeftButtonPressed) return;
        _pressed = true;
        _pressedAt = DateTime.UtcNow;
        Native.GetCursorPos(out _grab);
        _grabRect = _expanded ? IslandGeometry.Compact(_place, _desk!.Desk, _measure, Stored) : _shownRect;
        e.Handled = true;
    }

    /// <summary>Follows a press from the frame clock with the real cursor and button: moving the window under
    /// the pointer loses XAML's capture, so the drag never depends on it.</summary>
    private void FollowPress()
    {
        if (!_pressed || _desk is null) return;
        Native.GetCursorPos(out var at);
        var down = (Native.GetAsyncKeyState(0x01) & 0x8000) != 0;
        double dx = at.X - _grab.X, dy = at.Y - _grab.Y;
        if (!_dragging)
        {
            // A tap: OnReleased handles it (or the release landed elsewhere: forget the press).
            if (!down) { if (DateTime.UtcNow - _pressedAt > TimeSpan.FromMilliseconds(600)) _pressed = false; return; }
            if (Math.Abs(dx) + Math.Abs(dy) < 5 * Scale) return;
            _dragging = true;
            // Carried once a frame, in step with the screen, not on the 16 ms timer.
            if (!_framed) { _framed = true; Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += OnMorphFrame; }
            _expanded = false;
            _preview = _place;
            // The island keeps its compact free size under the pointer while carried.
            var w = IslandGeometry.CompactWidthDip(_measure) * Scale;
            var h = IslandGeometry.FreeHeight * Scale;
            var gx = Math.Clamp(_grab.X - _grabRect.Left, 0, w);
            _grabRect = Box.At(_grab.X - gx, _grab.Y - Math.Clamp(_grab.Y - _grabRect.Top, 0, h), w, h);
        }
        if (!down)
        {
            EndDrag(commit: true);
            return;
        }
        _dragRect = _grabRect.Offset(dx, dy);
        var d = _desk.Desk;
        var u = d.U;
        _preview = d.Env == HostEnv.Native
            ? PlacementRules.NativeZone(d.Screen, d.Taskbar, _dragRect, at.X, IslandGeometry.CompactWidthDip(_measure) * d.Scale, _preview, u)
            : PlacementRules.TopBandZone(d.Screen, d.FinderBar, IslandGeometry.CompactWidthDip(_measure) * d.Scale, at.X, _dragRect.Top, at.Y, _preview, u);
        _shapedPlace = (IslandPlacement)(-1);
    }

    private void OnReleased(object sender, PointerRoutedEventArgs e)
    {
        if (!_pressed || _dragging) return;
        _pressed = false;
        // Open: the folded island's place counts as the card's empty part, whatever of the card is drawn there.
        Native.GetCursorPos(out var at);
        if (_expanded && _foldRect.Contains(at.X, at.Y)) { Toggle(); e.Handled = true; return; }
        var c = _expanded ? _openCover : _cover;
        var pt = e.GetCurrentPoint(c).Position;
        if (c.ActualWidth > 0 && pt.X >= 0 && pt.Y >= 0 && pt.X <= c.ActualWidth && pt.Y <= c.ActualHeight) OpenMain();
        else Toggle();
        e.Handled = true;
    }

    private void EndDrag(bool commit)
    {
        if (!_pressed) return;
        _pressed = false;
        if (!_dragging) return;
        _dragging = false;
        _dragRectShown = true;
        if (!commit || _desk is null) { _morphWanted = true; _dragRectShown = false; Layout(); return; }
        var d = _desk.Desk;
        var place = _preview;
        switch (place)
        {
            case IslandPlacement.Free:
                App.Settings.SetDouble(SettingKeys.IslandFreeX, _dragRect.Left);
                App.Settings.SetDouble(SettingKeys.IslandFreeY, _dragRect.Top);
                break;
            case IslandPlacement.Finder:
                var bar = d.StatusStrip;
                var w = IslandGeometry.BarWidthDip(_measure, bar.Height / d.Scale) * d.Scale;
                App.Settings.FinderBarCenter = IslandGeometry.KeepRatio(bar, Box.At(_dragRect.CenterX - w / 2, bar.Top, w, bar.Height));
                break;
            case IslandPlacement.Tasker when d.Taskbar is { } t:
                App.Settings.SetDouble(SettingKeys.IslandTaskbarCenter, Math.Clamp((_dragRect.CenterX - t.Left) / t.Width, 0, 1));
                break;
        }
        SetPlace(place);
        Paint();
    }

    private void Toggle()
    {
        _expanded = !_expanded;
        _morphWanted = true;
        _shapedPlace = (IslandPlacement)(-1);
        if (_expanded) Native.SetWindowPos(Hwnd, Native.HWND_TOPMOST, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
        Layout();
        Paint();
    }

    /// <summary>The cover turns the island into the window (and the island goes, since they are one player).</summary>
    public static void OpenMain()
    {
        App.Window?.BringToFront();
    }

    private void OnRightTapped(object sender, RightTappedRoutedEventArgs e)
    {
        var menu = new MenuFlyout { ShouldConstrainToRootBounds = false };
        var open = new MenuFlyoutItem { Text = "打开 GluSpot" };
        open.Click += (_, _) => OpenMain();
        menu.Items.Add(open);
        menu.Items.Add(new MenuFlyoutSeparator());
        var env = _desk?.Desk.Env ?? HostEnv.Native;
        foreach (var p in PlacementRules.Available(env))
        {
            var item = new ToggleMenuFlyoutItem { Text = PlaceName(p, env), IsChecked = p == App.Settings.IslandPlacement };
            item.Click += (_, _) => SetPlace(p);
            menu.Items.Add(item);
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        var solid = App.Settings.IslandAppearance == IslandAppearance.Solid;
        foreach (var (label, value) in new[] { ("玻璃", IslandAppearance.Glass), ("纯色", IslandAppearance.Solid) })
        {
            var item = new ToggleMenuFlyoutItem { Text = label, IsChecked = (value == IslandAppearance.Solid) == solid };
            item.Click += (_, _) => { App.Settings.IslandAppearance = value; App.Settings.Save(); _shapedPlace = (IslandPlacement)(-1); Paint(); };
            menu.Items.Add(item);
        }
        var follow = new ToggleMenuFlyoutItem { Text = "随栏隐藏", IsChecked = App.Settings.HideWithBar };
        follow.Click += (_, _) => { App.Settings.HideWithBar = follow.IsChecked; App.Settings.Save(); };
        menu.Items.Add(follow);
        if (IsBar(_place))
        {
            var clear = new ToggleMenuFlyoutItem { Text = "透明栏", IsChecked = ClearBar };
            clear.Click += (_, _) => { SetClearBar(clear.IsChecked); };
            menu.Items.Add(clear);
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        var quit = new MenuFlyoutItem { Text = "退出 GluSpot" };
        quit.Click += (_, _) => App.Quit();
        menu.Items.Add(quit);
        menu.ShowAt(_shell, e.GetPosition(_shell));
        e.Handled = true;
    }

    public void SetClearBar(bool on)
    {
        App.Settings.SetBool(SettingKeys.IslandClearBar, on);
        App.Settings.Save();
        Paint();
    }

    public static string PlaceName(IslandPlacement p, HostEnv env) => p switch
    {
        IslandPlacement.Top => "吸顶",
        IslandPlacement.Free => "自由",
        IslandPlacement.Finder => env == HostEnv.DockFinder ? "状态栏（MyFinder）" : "状态栏（顶部）",
        _ => "任务栏",
    };

    public void Close2()
    {
        _tick.Stop();
        Close();
    }

    /// <summary>CI's walk-through: the main window minimised, a made-up song, every place open and folded in
    /// both looks, each one photographed into %LOCALAPPDATA%\GluSpot\shots for review.</summary>
    public async Task SmokeAsync()
    {
        var shots = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GluSpot", "shots");
        Directory.CreateDirectory(shots);
        var n = 0;
        void Shot(string name, bool full = false)
        {
            try
            {
                var screen = _desk?.Desk.Screen ?? new Box(0, 0, 1024, 768);
                var r = full ? screen : _shownRect.Inflate(48 * Scale);
                r = new Box(Math.Max(screen.Left, r.Left), Math.Max(screen.Top, r.Top), Math.Min(screen.Right, r.Right), Math.Min(screen.Bottom, r.Bottom));
                int w = (int)r.Width, h = (int)r.Height;
                if (ScreenSampler.Grab((int)r.Left, (int)r.Top, w, h) is { } px)
                    PngFile.Write(Path.Combine(shots, $"{n++:00}-{name}.png"), px, w, h);
            }
            catch (Exception e) { CrashLog.Write("shot", e); }
        }

        var lines = new List<LyricLine>
        {
            new(0, 4000, "风吹过山谷的时候", new List<LyricWord>()) { Translation = "When the wind crosses the valley" },
            new(4000, 8000, "我听见你轻轻唱起那首歌", new List<LyricWord>()) { Translation = "I hear you softly sing that song" },
            new(8000, 12000, "Under the summer light", new List<LyricWord>()),
        };
        _demo = new DemoSong(new Song("demo", "夏日回声 Summer Echo", "GluSpot Demo Band", "Demo", "", 200000),
            new LyricSheet(lines), new Rgb(0.42, 0.30, 0.78), 5000);
        var keepPlace = App.Settings.IslandPlacement;
        var keepLook = App.Settings.IslandAppearance;
        var main = App.Window?.AppWindow.Presenter as OverlappedPresenter;
        main?.Minimize();
        await Task.Delay(600);
        _force = true;
        _lookedAt = DateTime.MinValue;
        _measureKey = "";
        Refresh();
        await Task.Delay(500);
        var env = _desk?.Desk.Env ?? HostEnv.Native;
        CrashLog.Write("smoke", $"island env {env}, fullscreen {_desk?.Fullscreen}, taskbar {_desk?.Desk.Taskbar}, occupied {_desk?.Desk.TaskbarOccupied.Count}, scale {Scale}");
        Shot("desktop", full: true);
        foreach (var look in new[] { IslandAppearance.Glass, IslandAppearance.Solid })
        {
            App.Settings.IslandAppearance = look;
            foreach (var p in PlacementRules.Available(env))
            {
                App.Settings.IslandPlacement = p;
                _place = p;
                _shapedPlace = (IslandPlacement)(-1);
                _lineIndex = -2;
                UpdateLyric();
                Layout();
                Paint();
                await Task.Delay(900);
                Shot($"{p}-{look}-compact".ToLowerInvariant());
                CrashLog.Write("smoke", $"sizes {p}: drawn {_drawn.X},{_drawn.Y} {_drawn.Width}x{_drawn.Height}; window {AppWindow.Position.X},{AppWindow.Position.Y} {AppWindow.Size.Width}x{AppWindow.Size.Height}; client {AppWindow.ClientSize.Width}x{AppWindow.ClientSize.Height}; xaml {_root.ActualWidth:0.#}x{_root.ActualHeight:0.#} @ {_root.XamlRoot?.RasterizationScale}; children {Native.FitContent(Hwnd)}; shell {_shell.Margin.Left:0.#},{_shell.Margin.Top:0.#} {_shell.ActualWidth:0.#}x{_shell.ActualHeight:0.#}");
                Toggle();
                Paint();
                await Task.Delay(900);
                Shot($"{p}-{look}-open".ToLowerInvariant());
                Toggle();
            }
        }
        Shot("last-full", full: true);

        // The lights: the long one from the cover, then a press's ring from play / pause.
        App.Settings.IslandAppearance = IslandAppearance.Glass;
        App.Settings.IslandPlacement = IslandPlacement.Top;
        _place = IslandPlacement.Top;
        _shapedPlace = (IslandPlacement)(-1);
        Layout();
        Paint();
        Toggle();
        Paint();
        await Task.Delay(900);
        _ripples.Album(Centre(_openCover));
        await Task.Delay(550);
        Shot("ripple-album");
        await Task.Delay(1400);
        _ripples.Press(Centre(_play), IslandKey.Side);
        await Task.Delay(110);
        Shot("ripple-press");
        Toggle();
        await Task.Delay(400);


        // Real drags with the mouse: to the top edge, onto the taskbar, back to the middle.
        App.Settings.IslandAppearance = IslandAppearance.Glass;
        App.Settings.IslandPlacement = IslandPlacement.Free;
        _place = IslandPlacement.Free;
        Layout();
        await Task.Delay(1000);
        var screen = _desk?.Desk.Screen ?? new Box(0, 0, 1024, 768);
        var targets = new List<(string Name, double X, double Y)>
        {
            ("to-top", screen.CenterX + 120, screen.Top + 12),
            ("to-taskbar", screen.Left + 160, screen.Bottom - 20),
            ("to-middle", screen.CenterX, screen.CenterY),
        };
        foreach (var (name, tx, ty) in targets)
        {
            int sx = (int)_shownRect.Left + 30, sy = (int)_shownRect.CenterY;
            Native.SetCursorPos(sx, sy);
            await Task.Delay(120);
            Native.mouse_event(Native.MOUSEEVENTF_LEFTDOWN, 0, 0, 0, 0);
            await Task.Delay(120);
            for (var k = 1; k <= 12; k++)
            {
                Native.SetCursorPos((int)(sx + (tx - sx) * k / 12), (int)(sy + (ty - sy) * k / 12));
                await Task.Delay(40);
            }
            await Task.Delay(150);
            var during = _preview;
            Native.mouse_event(Native.MOUSEEVENTF_LEFTUP, 0, 0, 0, 0);
            await Task.Delay(400);
            CrashLog.Write("smoke", $"drag {name}: preview {during}, kept {App.Settings.IslandPlacement}, drawn {_drawn.X},{_drawn.Y} {_drawn.Width}x{_drawn.Height}");
            Shot($"drag-{name}");
        }
        App.Settings.IslandPlacement = keepPlace;
        App.Settings.IslandAppearance = keepLook;
        _place = keepPlace;
        _demo = null;
        _force = false;
        _measureKey = "";
        _lookedAt = DateTime.MinValue;
        main?.Restore();
        await Task.Delay(600);
        Shot("main-settings", full: true);
        CrashLog.Write("smoke", $"island shots {n}, material {_material?.Kind}");
    }
}
