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

    // Visual tree.
    // Alpha 1/255, not 0: XAML then repaints the whole window on every resize, so no stale pixels from the
    // previous size stay in the corners the island leaves empty.
    private readonly Grid _root = new() { Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0)) };
    private readonly Grid _shell = new();
    private readonly Border _glass = new() { BorderThickness = new Thickness(1) };
    private readonly Border _face = new();
    private readonly Grid _compact = new();
    private readonly Border _cover = new() { CornerRadius = new CornerRadius(4) };
    private readonly ImageBrush _coverBrush = new() { Stretch = Stretch.UniformToFill };
    private readonly TextBlock _line = Text(15, FontWeights.Bold);
    private readonly TextBlock _trans = Text(11, FontWeights.SemiBold);
    private readonly Grid _open = new() { Visibility = Visibility.Collapsed };
    private readonly Border _openCover = new() { Width = 30, Height = 30, CornerRadius = new CornerRadius(7) };
    private readonly ImageBrush _openCoverBrush = new() { Stretch = Stretch.UniformToFill };
    private readonly TextBlock _title = Text(13, FontWeights.Bold);
    private readonly TextBlock _artist = Text(10, FontWeights.SemiBold);
    private readonly Button _pause = Transport("");
    private readonly Button _next = Transport("");
    private readonly TextBlock[] _rows = [Text(13, FontWeights.SemiBold), Text(16, FontWeights.Bold), Text(13, FontWeights.SemiBold)];
    private string _coverUrl = "";
    private int _lineIndex = -2;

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
        if (AppWindow.Presenter is OverlappedPresenter p)
        {
            p.SetBorderAndTitleBar(false, false);
            p.IsResizable = false;
            p.IsMaximizable = false;
            p.IsMinimizable = false;
            p.IsAlwaysOnTop = true;
        }
        AppWindow.IsShownInSwitchers = false;
        // No caption buttons' backplate: it showed as a white 46 px block at the right end.
        ExtendsContentIntoTitleBar = true;
        var tb = AppWindow.TitleBar;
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
        var h = Hwnd;
        // A tool window that never takes focus from the app the user is in.
        var ex = (long)Native.GetWindowLongPtr(h, Native.GWL_EXSTYLE);
        Native.SetWindowLongPtr(h, Native.GWL_EXSTYLE, (nint)(ex | Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE));
        // A bare popup: no caption, no sizing frame (which Windows draws as a light border).
        var style = (long)Native.GetWindowLongPtr(h, Native.GWL_STYLE);
        var visible = style & Native.WS_VISIBLE;
        Native.SetWindowLongPtr(h, Native.GWL_STYLE, (nint)(Native.WS_POPUP | Native.WS_CLIPCHILDREN | Native.WS_CLIPSIBLINGS | visible));
        // Nothing painted under the XAML: no class background, and the whole client is DWM frame, so pixels
        // the island leaves empty show the desktop instead of white.
        Native.SetClassLongPtr(h, Native.GCLP_HBRBACKGROUND, 0);
        var all = new Native.MARGINS { Left = -1, Right = -1, Top = -1, Bottom = -1 };
        Native.DwmExtendFrameIntoClientArea(h, ref all);
        // No system border or rounding: the island draws its own outline.
        int none = unchecked((int)0xFFFFFFFE), square = 1;
        Native.DwmSetWindowAttribute(h, 34, ref none, 4);
        Native.DwmSetWindowAttribute(h, 33, ref square, 4);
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

    private static Button Transport(string glyph) => new()
    {
        Content = new FontIcon { Glyph = glyph, FontSize = 16 },
        Width = 36,
        Height = 36,
        Padding = new Thickness(0),
        CornerRadius = new CornerRadius(18),
        Background = new SolidColorBrush(Colors.Transparent),
        BorderThickness = new Thickness(0),
    };

    private void BuildTree()
    {
        _cover.Background = _coverBrush;
        _openCover.Background = _openCoverBrush;

        // Compact: cover, then the line centred in the rest (the translation under it on top).
        _compact.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _compact.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1, Margin = new Thickness(10, 0, 10, 0) };
        _line.HorizontalAlignment = HorizontalAlignment.Center;
        _trans.HorizontalAlignment = HorizontalAlignment.Center;
        _trans.Opacity = 0.7;
        words.Children.Add(_line);
        words.Children.Add(_trans);
        Grid.SetColumn(words, 1);
        _compact.Children.Add(_cover);
        _compact.Children.Add(words);

        // Expanded: cover, title and artist, pause and next; three lyric rows.
        _open.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _open.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _open.Padding = new Thickness(12, 11, 12, 8);
        var head = new Grid { ColumnSpacing = 12 };
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var names = new StackPanel { Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        names.Children.Add(_title);
        names.Children.Add(_artist);
        _artist.Opacity = 0.55;
        Grid.SetColumn(names, 1);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, Margin = new Thickness(0, 0, 4, 0) };
        buttons.Children.Add(_pause);
        buttons.Children.Add(_next);
        Grid.SetColumn(buttons, 2);
        _pause.Click += (_, _) => App.Playback.TogglePause();
        _next.Click += (_, _) => _ = App.Playback.NextAsync();
        head.Children.Add(_openCover);
        head.Children.Add(names);
        head.Children.Add(buttons);
        var rows = new StackPanel { Spacing = 4, Margin = new Thickness(2, 8, 2, 0) };
        foreach (var r in _rows) rows.Children.Add(r);
        _rows[0].Opacity = 0.45;
        _rows[2].Opacity = 0.45;
        Grid.SetRow(rows, 1);
        _open.Children.Add(head);
        _open.Children.Add(rows);

        _shell.HorizontalAlignment = HorizontalAlignment.Left;
        _shell.VerticalAlignment = VerticalAlignment.Top;
        _shell.Children.Add(_glass);
        _shell.Children.Add(_face);
        _shell.Children.Add(_compact);
        _shell.Children.Add(_open);
        _root.Children.Add(_shell);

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
        if (song is { } s && s.ArtworkUrl != _coverUrl)
        {
            _coverUrl = s.ArtworkUrl;
            var img = Format.Cover(s.ArtworkUrl, 96);
            _coverBrush.ImageSource = img;
            _openCoverBrush.ImageSource = img;
        }
        // No cover yet: a quiet grey square where it will be.
        _cover.Background = _coverBrush.ImageSource is null ? new SolidColorBrush(Color.FromArgb(90, 128, 128, 128)) : _coverBrush;
        _openCover.Background = _openCoverBrush.ImageSource is null ? new SolidColorBrush(Color.FromArgb(90, 128, 128, 128)) : _openCoverBrush;
        _title.Text = song?.Title ?? "";
        _artist.Text = song?.Artist ?? "";
        ((FontIcon)_pause.Content).Glyph = p.IsPlaying ? "" : "";
        Layout();
    }

    /// <summary>The place the user chose, from the menu or settings.</summary>
    public void SetPlace(IslandPlacement place)
    {
        App.Settings.IslandPlacement = place;
        App.Settings.Save();
        _fullscreen.ManualChange();
        _place = place;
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
        if (IsBar(_place) && now - _sampledAt > TimeSpan.FromMilliseconds(400) && !_dragging)
        {
            _sampledAt = now;
            var bar = _place == IslandPlacement.Finder ? _desk?.Desk.StatusStrip : _desk?.Desk.Taskbar;
            if (bar is { } b)
            {
                var r = new Box(_drawn.X, _drawn.Y, _drawn.X + _drawn.Width, _drawn.Y + _drawn.Height);
                var m = ScreenSampler.Sample(b, r, _place == IslandPlacement.Finder);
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
        if (!_dragging) _place = place;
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
                Refresh();
                AppWindow.Show(false);
                Native.SetWindowPos(Hwnd, Native.HWND_TOPMOST, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
            }
        }
    }

    // Layout

    private void Layout()
    {
        if (_hidden || _desk is null) return;
        var d = _desk.Desk;
        var place = _dragging ? _preview : _place;
        var compact = _dragging ? _dragRect : IslandGeometry.Compact(place, d, _measure, Stored);
        if (!_dragging)
        {
            // Follow a bar that slides 1:1 (§ 5.1): the live rectangle against the resting one.
            var (finder, taskbar) = _probe.Live();
            if (place == IslandPlacement.Finder && finder is { } f && d.FinderBar is { } fr) compact = compact.Offset(0, f.Top - fr.Top);
            if (place == IslandPlacement.Tasker && taskbar is { } t && d.Taskbar is { } tr) compact = compact.Offset(0, t.Top - tr.Top);
            if (_expanded && Math.Abs(compact.Top - IslandGeometry.Compact(place, d, _measure, Stored).Top) > 2) _expanded = false;
        }
        var open = IslandGeometry.Open(place, compact, d, _measure);
        var shown = _expanded ? open : compact;
        var frame = _expanded && IsBar(place) ? open.Union(compact) : shown;
        var rect = new RectInt32((int)Math.Round(frame.Left), (int)Math.Round(frame.Top),
            Math.Max(1, (int)Math.Round(frame.Width)), Math.Max(1, (int)Math.Round(frame.Height)));
        if (!rect.Equals(_drawn))
        {
            _drawn = rect;
            AppWindow.MoveAndResize(rect);
        }
        var k = _root.XamlRoot?.RasterizationScale ?? Scale;
        _shell.Margin = new Thickness((shown.Left - frame.Left) / k, (shown.Top - frame.Top) / k, 0, 0);
        _shell.Width = Math.Round(shown.Width) / k;
        _shell.Height = Math.Round(shown.Height) / k;
        Shape(place, shown.Height / k);
    }

    private IslandPlacement _shapedPlace = (IslandPlacement)(-1);
    private bool _shapedOpen;
    private double _shapedHeight;

    /// <summary>Corners, the compact layout and the face, when the place or state changed.</summary>
    private void Shape(IslandPlacement place, double h)
    {
        if (place == _shapedPlace && _expanded == _shapedOpen && Math.Abs(h - _shapedHeight) < 0.5) return;
        _shapedPlace = place;
        _shapedOpen = _expanded;
        _shapedHeight = h;
        var (top, bottom) = IslandGeometry.Corners(place, _expanded, h);
        var c = new CornerRadius(top, top, bottom, bottom);
        _glass.CornerRadius = c;
        _face.CornerRadius = c;
        _shell.CornerRadius = c;
        _compact.Visibility = _expanded ? Visibility.Collapsed : Visibility.Visible;
        _open.Visibility = _expanded ? Visibility.Visible : Visibility.Collapsed;
        // Cover inset 4 (6 when free); in a bar the cover is the bar's height less 8.
        var inset = place == IslandPlacement.Free ? 6 : 4;
        var both = place == IslandPlacement.Top && _measure.Translated;
        var side = Math.Max(8, (both ? h - 15 : h) - inset * 2);
        _cover.Width = side;
        _cover.Height = side;
        _cover.CornerRadius = new CornerRadius(Math.Min(5, side / 5));
        _cover.Margin = new Thickness(IsBar(place) ? 6 : inset, 0, 0, 0);
        _line.FontSize = IsBar(place) ? 13 : 15;
        _line.HorizontalAlignment = IsBar(place) ? HorizontalAlignment.Left : HorizontalAlignment.Center;
        _trans.Visibility = both ? Visibility.Visible : Visibility.Collapsed;
        Paint();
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
        var h = Math.Max(1, _shell.Height is double v && !double.IsNaN(v) ? v : 36);

        if (IsBar(place) && !_expanded)
        {
            // In a bar: no face; cover and line in the bar's ink; clear glass only under the pointer,
            // fainter over a clear bar so it never reads as a grey brick (§ 6.2.4).
            var barColor = _material is { } m ? new Rgb(m.R / 255.0, m.G / 255.0, m.B / 255.0) : Rgb.Black;
            ink = InkFor(barColor);
            _face.Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0));
            _glass.Visibility = _hover || _dragging ? Visibility.Visible : Visibility.Collapsed;
            GlassLook(atTop: false, strength: ClearBar ? 0.6 : 1);
        }
        else if (IsBar(place))
        {
            // The card out of a bar: over a clear bar, high-clarity glass; else the bar's own colour.
            _glass.Visibility = Visibility.Visible;
            GlassLook(atTop: false, strength: 1);
            if (_material is { } m && !ClearBar)
            {
                var c = new Rgb(m.R / 255.0, m.G / 255.0, m.B / 255.0);
                _face.Background = new SolidColorBrush(Ui(c, Math.Max(0.85, m.Alpha)));
                ink = InkFor(c);
            }
            else if (solid) _face.Background = new SolidColorBrush(Ui(face));
            else _face.Background = BottomFade(face, h, 15);
        }
        else if (solid)
        {
            _glass.Visibility = Visibility.Collapsed;
            _face.Background = flaredTop ? Hairline(face, h) : new SolidColorBrush(Ui(face));
        }
        else
        {
            _glass.Visibility = Visibility.Visible;
            GlassLook(atTop, strength: 1);
            _face.Background = flaredTop ? Hairline(face, h, fadeBottom: _expanded ? 15 : 12) : BottomFade(face, h, _expanded ? 15 : 12);
        }

        var inkBrush = new SolidColorBrush(Ui(ink, ink == Rgb.White ? 1 : 0.96));
        _line.Foreground = inkBrush;
        _trans.Foreground = inkBrush;
        _title.Foreground = inkBrush;
        _artist.Foreground = inkBrush;
        foreach (var r in _rows) r.Foreground = inkBrush;
        ((FontIcon)_pause.Content).Foreground = inkBrush;
        ((FontIcon)_next.Content).Foreground = inkBrush;
    }

    /// <summary>The clear glass layer: a faint sheen and a 1 px rim lit from above (dim at a screen edge).</summary>
    private void GlassLook(bool atTop, double strength)
    {
        var sheen = new LinearGradientBrush { StartPoint = new global::Windows.Foundation.Point(0, 0), EndPoint = new global::Windows.Foundation.Point(0, 1) };
        sheen.GradientStops.Add(new GradientStop { Color = Color.FromArgb((byte)(0.10 * 255 * strength), 255, 255, 255), Offset = 0 });
        sheen.GradientStops.Add(new GradientStop { Color = Color.FromArgb((byte)(0.03 * 255 * strength), 255, 255, 255), Offset = 0.5 });
        sheen.GradientStops.Add(new GradientStop { Color = Color.FromArgb((byte)(0.07 * 255 * strength), 255, 255, 255), Offset = 1 });
        var rim = new LinearGradientBrush { StartPoint = new global::Windows.Foundation.Point(0, 0), EndPoint = new global::Windows.Foundation.Point(0, 1) };
        rim.GradientStops.Add(new GradientStop { Color = Color.FromArgb((byte)((atTop ? 0.15 : 0.8) * 255 * strength), 255, 255, 255), Offset = 0 });
        rim.GradientStops.Add(new GradientStop { Color = Color.FromArgb((byte)(0.18 * 255 * strength), 255, 255, 255), Offset = 0.5 });
        rim.GradientStops.Add(new GradientStop { Color = Color.FromArgb((byte)(0.5 * 255 * strength), 255, 255, 255), Offset = 1 });
        _glass.Background = sheen;
        _glass.BorderBrush = rim;
    }

    /// <summary>The face solid down to the bottom band, then easing into the glass lip (fade × 0.6 inset, feathered).</summary>
    private static LinearGradientBrush BottomFade(Rgb face, double h, double fade)
    {
        var lip = Math.Clamp(fade * 0.6 / h, 0.02, 0.4);
        var feather = Math.Clamp(fade * 0.55 / h, 0.02, 0.3);
        var b = new LinearGradientBrush { StartPoint = new global::Windows.Foundation.Point(0, 0), EndPoint = new global::Windows.Foundation.Point(0, 1) };
        b.GradientStops.Add(new GradientStop { Color = Ui(face), Offset = 0 });
        b.GradientStops.Add(new GradientStop { Color = Ui(face), Offset = Math.Max(0, 1 - lip - feather) });
        b.GradientStops.Add(new GradientStop { Color = Ui(face, 0), Offset = 1 - lip * 0.2 });
        return b;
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
            var lip = Math.Clamp(fadeBottom * 0.6 / h, 0.02, 0.4);
            b.GradientStops.Add(new GradientStop { Color = Ui(face), Offset = Math.Max(0.1, 1 - lip - Math.Clamp(fadeBottom * 0.55 / h, 0.02, 0.3)) });
            b.GradientStops.Add(new GradientStop { Color = Ui(face, 0), Offset = 1 - lip * 0.2 });
        }
        else b.GradientStops.Add(new GradientStop { Color = Ui(face), Offset = 1 });
        return b;
    }

    // Lyrics

    private void UpdateLyric()
    {
        var p = App.Playback;
        var lines = Sheet.Lines;
        var pos = _demo is { } demo ? demo.AtMs : (int)p.Position.TotalMilliseconds + Reading.LeadMs;
        var i = Sheet.IndexAt(pos);
        if (i == _lineIndex) return;
        _lineIndex = i;
        string At(int k) => k >= 0 && k < lines.Count ? lines[k].Text : "";
        var current = i >= 0 ? At(i) : Song?.Title ?? "";
        if (lines.Count == 0) current = Song is { } s ? $"{s.Title} - {s.Artist}" : "";
        _line.Text = current;
        _trans.Text = i >= 0 && i < lines.Count ? lines[i].Translation : "";
        _rows[0].Text = At(i - 1);
        _rows[1].Text = string.IsNullOrEmpty(current) ? " " : current;
        _rows[2].Text = At(i + 1);
        if (Field() is not null) Paint();
    }

    // Pointer: click opens / folds, the cover becomes the window, dragging moves between places.

    private void OnPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(_shell).Properties.IsLeftButtonPressed) return;
        _pressed = true;
        _pressedAt = DateTime.UtcNow;
        Native.GetCursorPos(out _grab);
        _grabRect = new Box(_drawn.X, _drawn.Y, _drawn.X + _drawn.Width, _drawn.Y + _drawn.Height);
        if (_expanded) _grabRect = IslandGeometry.Compact(_place, _desk!.Desk, _measure, Stored);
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
            ? PlacementRules.NativeZone(d.Screen, d.Taskbar, _dragRect, _preview, u)
            : PlacementRules.TopBandZone(d.Screen, d.FinderBar, IslandGeometry.CompactWidthDip(_measure) * d.Scale, at.X, _dragRect.Top, at.Y, _preview, u);
        _shapedPlace = (IslandPlacement)(-1);
    }

    private void OnReleased(object sender, PointerRoutedEventArgs e)
    {
        if (!_pressed || _dragging) return;
        _pressed = false;
        var c = _expanded ? _openCover : _cover;
        var pt = e.GetCurrentPoint(c).Position;
        if (c.Visibility == Visibility.Visible && pt.X >= 0 && pt.Y >= 0 && pt.X <= c.ActualWidth && pt.Y <= c.ActualHeight) OpenMain();
        else Toggle();
        e.Handled = true;
    }

    private void EndDrag(bool commit)
    {
        if (!_pressed) return;
        _pressed = false;
        if (!_dragging) return;
        _dragging = false;
        if (!commit || _desk is null) { Layout(); return; }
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
            case IslandPlacement.Top when d.Env == HostEnv.Native:
                App.Settings.SetDouble(SettingKeys.IslandTopCenter, Math.Clamp((_dragRect.CenterX - d.Screen.Left) / d.Screen.Width, 0, 1));
                break;
        }
        SetPlace(place);
        Paint();
    }

    private void Toggle()
    {
        _expanded = !_expanded;
        _shapedPlace = (IslandPlacement)(-1);
        if (_expanded) Native.SetWindowPos(Hwnd, Native.HWND_TOPMOST, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
        Layout();
    }

    /// <summary>The cover turns the island into the window (and the island goes, since they are one player).</summary>
    public static void OpenMain()
    {
        if (App.Window is not { } w) return;
        w.AppWindow.Show();
        if (w.AppWindow.Presenter is OverlappedPresenter p && p.State == OverlappedPresenterState.Minimized) p.Restore();
        w.Activate();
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
            var item = new RadioMenuFlyoutItem { Text = PlaceName(p, env), GroupName = "place", IsChecked = p == App.Settings.IslandPlacement };
            item.Click += (_, _) => SetPlace(p);
            menu.Items.Add(item);
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        var solid = App.Settings.IslandAppearance == IslandAppearance.Solid;
        foreach (var (label, value) in new[] { ("玻璃", IslandAppearance.Glass), ("纯色", IslandAppearance.Solid) })
        {
            var item = new RadioMenuFlyoutItem { Text = label, GroupName = "look", IsChecked = (value == IslandAppearance.Solid) == solid };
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
                var r = full ? screen : new Box(_drawn.X, _drawn.Y, _drawn.X + _drawn.Width, _drawn.Y + _drawn.Height).Inflate(48 * Scale);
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
                await Task.Delay(400);
                Shot($"{p}-{look}-compact".ToLowerInvariant());
                CrashLog.Write("smoke", $"sizes {p}: drawn {_drawn.X},{_drawn.Y} {_drawn.Width}x{_drawn.Height}; window {AppWindow.Position.X},{AppWindow.Position.Y} {AppWindow.Size.Width}x{AppWindow.Size.Height}; client {AppWindow.ClientSize.Width}x{AppWindow.ClientSize.Height}; xaml {_root.ActualWidth:0.#}x{_root.ActualHeight:0.#} @ {_root.XamlRoot?.RasterizationScale}; shell {_shell.Margin.Left:0.#},{_shell.Margin.Top:0.#} {_shell.ActualWidth:0.#}x{_shell.ActualHeight:0.#}");
                Toggle();
                Paint();
                await Task.Delay(400);
                Shot($"{p}-{look}-open".ToLowerInvariant());
                Toggle();
            }
        }
        Shot("last-full", full: true);

        // Real drags with the mouse: to the top edge, onto the taskbar, back to the middle.
        App.Settings.IslandAppearance = IslandAppearance.Glass;
        App.Settings.IslandPlacement = IslandPlacement.Free;
        _place = IslandPlacement.Free;
        Layout();
        await Task.Delay(300);
        var screen = _desk?.Desk.Screen ?? new Box(0, 0, 1024, 768);
        var targets = new List<(string Name, double X, double Y)>
        {
            ("to-top", screen.CenterX + 120, screen.Top + 12),
            ("to-taskbar", screen.Left + 160, screen.Bottom - 20),
            ("to-middle", screen.CenterX, screen.CenterY),
        };
        foreach (var (name, tx, ty) in targets)
        {
            int sx = _drawn.X + 30, sy = _drawn.Y + _drawn.Height / 2;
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
