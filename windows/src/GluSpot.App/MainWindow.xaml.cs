using System.Numerics;
using GluSpot.Core.Colors;
using GluSpot.Core.Net;
using GluSpot.Core.Settings;
using GluSpot.Windows;
using GluSpot.Windows.Island;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;
using FontWeight = global::Windows.UI.Text.FontWeight;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using QRCoder;
using global::Windows.Storage.Streams;
using global::Windows.UI;
using VirtualKey = global::Windows.System.VirtualKey;

namespace GluSpot.App;

public sealed partial class MainWindow : Window
{
    private readonly DispatcherQueue _ui;
    private readonly DispatcherQueueTimer _clock;
    private readonly TabsBar _tabs = new();
    private readonly MusicBar _bar = new();
    private readonly WindowKeys _keys;
    private readonly SolidColorBrush _plain = new(Ink.Ui(Rgb.DarkBase));
    private readonly LinearGradientBrush _edge = new() { StartPoint = new global::Windows.Foundation.Point(0, 0), EndPoint = new global::Windows.Foundation.Point(0, 1) };
    private readonly Dictionary<int, List<Route>> _paths = [];
    private readonly FrameworkElement?[] _tabPages = new FrameworkElement?[4];
    private int _tab;
    private Pane? _pointer;
    private string? _songId;
    private DateTime _lastTick = DateTime.Now;
    private DispatcherQueueTimer? _toastTimer;

    public MainWindow()
    {
        // See-through from the start (as the island): set before the content, or the window keeps its theme fill.
        SystemBackdrop = new TransparentBackdrop();
        InitializeComponent();
        _ui = DispatcherQueue.GetForCurrentThread();
        // Content runs under the title bar, as on the Mac: the capsules sit in the window's top strip and the rest of
        // that strip drags the window.
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(DragRegion);
        _caption = DragRegion;
        DragRegion.SizeChanged += (_, _) => Passthrough();
        AppWindow.Resize(new global::Windows.Graphics.SizeInt32(1180, 760));
        AppWindow.TitleBar.ButtonBackgroundColor = Colors.Transparent;
        AppWindow.TitleBar.ButtonInactiveBackgroundColor = Colors.Transparent;
        // 方案 A: no system buttons; the window's own keys sit in the capsules (WindowKeys). A bare popup, sized by its edges.
        Frameless();
        Corner();

        Plain.Fill = _plain;
        Edge.Fill = _edge;
        for (var i = 0; i < 3; i++) _edge.GradientStops.Add(new GradientStop { Offset = i * 0.5 });
        Divider.Fill = Ink.Fill(8);
        TabsSlot.Children.Add(_tabs);
        BarSlot.Children.Add(_bar);
        BarHost.SizeChanged += (_, e) => { if (!_phone) BarSlot.Width = Math.Min(560, e.NewSize.Width); };
        Root.SizeChanged += (_, e) => Arrange(e.NewSize.Width);
        // QQ 音乐's and Bilibili's accounts show on 我的 when they come or go.
        App.AccountsChanged += (_, _) => _ui.TryEnqueue(() => (_tabPages[3] as MePage)?.Build());
        _keys = new WindowKeys(glass: true);
        IslandSlot.Children.Add(_keys);
        _tabs.Picked += i => { if (Player.IsOpen) ClosePlayer(); SelectTab(i); };
        _bar.OpenRequested += () => { if (App.Playback.Current is not null) OpenPlayer(); };
        // The capsules sit over the drag strip: they take the pointer themselves.
        foreach (var e in new FrameworkElement[] { TabsSlot, BarSlot, IslandSlot, TopBar, Player.Bar }.Concat(_tabs.Hits).Concat(_bar.Hits).Concat(_keys.Hits))
            e.SizeChanged += (_, _) => Passthrough();
        Player.HitsChanged += Passthrough;
        LeftHost.PointerEntered += (_, _) => _pointer = Pane.Left;
        RightHost.PointerEntered += (_, _) => _pointer = Pane.Right;

        // Closing the window while a song is loaded keeps it playing in the background, with the island (when it is
        // on) and the tray icon; 退出 on the island's or the tray's menu quits.
        // Closing (Alt+F4, the taskbar) only hides the window: quitting is the tray icon's 退出 alone.
        AppWindow.Closing += (_, e) =>
        {
            App.History.Flush();
            if (App.Quitting) return;
            e.Cancel = true;
            AppWindow.Hide();
        };
        // Minimised by any way (Win+Down, the taskbar, a shortcut) is the island too: off the taskbar, in the tray.
        AppWindow.Changed += (_, e) =>
        {
            if (AppWindow.IsVisible && AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized })
                _ui.TryEnqueue(ShrinkToIsland);
        };
        App.Playback.StateChanged += (_, _) => _ui.TryEnqueue(OnPlayback);
        App.Playback.ExtrasChanged += (_, _) => _ui.TryEnqueue(Restyle);
        Root.ActualThemeChanged += (_, _) => Restyle();
        _clock = _ui.CreateTimer();
        _clock.Interval = TimeSpan.FromMilliseconds(250);
        _clock.Tick += (_, _) => Tick();
        _clock.Start();
        Root.Loaded += async (_, _) =>
        {
            Restyle();
            SelectTab(0);
            OnPlayback();
            if (Environment.GetCommandLineArgs().Contains("--smoke")) await SmokeAsync();
            await RefreshAccountAsync();
        };
    }

    // Look: the library takes the cover's colour, as on the phone (MacRootView.base).

    /// <summary>Background, inks and accent from the theme, the setting and the playing cover.</summary>
    public void Restyle()
    {
        var dark = Root.ActualTheme == ElementTheme.Dark;
        var s = App.Settings;
        var p = App.Playback;
        var plain = dark ? Rgb.DarkBase : Rgb.LightBase;
        var page = plain;
        if (p.Current is not null && p.Tint is { } tint)
        {
            page = s.Background switch
            {
                BackgroundStyle.Dynamic => plain,
                BackgroundStyle.SolidAlbum => Tint.SolidSurface(tint, dark, s.GetDouble(SettingKeys.SolidMix) ?? Tint.DefaultSolidMix),
                _ => p.Plan.Pair(dark, Math.Min(SeaColors.SeaMixMost, s.GetDouble(SettingKeys.SeaMix) ?? 0.4)).Before,
            };
        }
        var follow = (s.GetString(SettingKeys.AccentMode) ?? "follow") == "follow";
        var own = Rgb.FromHex((int)(s.GetDouble(SettingKeys.AccentColor) ?? 0x007AFF));
        var accent = Tint.Accent(follow && p.Tint is { } t2 ? t2 : own, page, dark);
        Ink.Set(dark, page, accent);

        var dynamic = s.Background == BackgroundStyle.Dynamic && p.Current is not null;
        Blobs.Visibility = dynamic ? Visibility.Visible : Visibility.Collapsed;
        if (dynamic) Blobs.SetDynamic(p.Pool, dark, p.IsPlaying && !Player.IsOpen);
        // One colour fades into the next over 1.3 s.
        var fade = new ColorAnimation { To = Ink.Ui(page), Duration = TimeSpan.FromSeconds(1.3), EnableDependentAnimation = true, EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut } };
        Storyboard.SetTarget(fade, _plain);
        Storyboard.SetTargetProperty(fade, "Color");
        var board = new Storyboard();
        board.Children.Add(fade);
        board.Begin();
        _edge.GradientStops[0].Color = Ink.Ui(page, 0.82);
        _edge.GradientStops[1].Color = Ink.Ui(page, 0.45);
        _edge.GradientStops[2].Color = Ink.Ui(page, 0);
        _bar.Refresh();
        Player.Restyle();
    }

    // Playback

    private void OnPlayback()
    {
        var p = App.Playback;
        if (p.Current?.Id != _songId)
        {
            _songId = p.Current?.Id;
            if (p.Current is { } song && !GluSpot.Core.Library.Dj.IsVoice(song.Id)) App.History.Record(song);
            Restyle();
        }
        var has = p.Current is not null;
        // The play bar comes in from 90 % at its leading edge, fading up (MacTopBar: .compose(0.7, 400)).
        if (has && BarSlot.Visibility != Visibility.Visible)
        {
            BarSlot.Visibility = Visibility.Visible;
            BarSlot.CenterPoint = new Vector3(0, 25, 0);
            BarSlot.Scale = new Vector3(0.9f, 0.9f, 1);
            Motion.To(BarSlot, "Scale", Vector3.One, Spring.Compose(0.7, 400));
            Motion.FadeIn(BarSlot, 240);
            Passthrough();
        }
        else if (!has && BarSlot.Visibility == Visibility.Visible) { BarSlot.Visibility = Visibility.Collapsed; Passthrough(); }
        _bar.Refresh();
        if (p.Error is { } error) ShowError(error);
    }

    private void Tick()
    {
        var now = DateTime.Now;
        var ms = (long)(now - _lastTick).TotalMilliseconds;
        _lastTick = now;
        if (App.Playback.IsPlaying && App.Playback.Current is { } s && !GluSpot.Core.Library.Dj.IsVoice(s.Id)) App.History.Heard(ms, s.Id);
        _bar.Tick();
        (_tabPages[3] as MePage)?.Tick();
    }

    /// <summary>The window's frame without the system's title bar and buttons; the border and its resizing stay.</summary>
    /// <summary>The window's corner, as on the Mac: concentric with the capsules in it (the tab bar's 25 plus its gap of 8).
    /// Windows 11 rounds every window by 8, which no capsule inside could follow; so the window is see-through, the
    /// system leaves its corners square and unbordered, and the content is cut to this corner by the frame Border (XAML clips a
    /// Border's child to its rounded corners, anti-aliased) with its own hairline. Maximized or full screen it is square.</summary>
    public const double WindowCorner = 33;
    private readonly Microsoft.UI.Xaml.Shapes.Rectangle _rim = new() { IsHitTestVisible = false, StrokeThickness = 1 };

    private void Corner()
    {
        var h = WinRT.Interop.WindowNative.GetWindowHandle(this);
        // The see-through backdrop alone left the corners black: as the island does, the frame is pulled over the
        // whole window and the class erases in black, which the frame shows as clear.
        int noBackdrop = 1;
        GluSpot.Windows.Island.Native.DwmSetWindowAttribute(h, 38, ref noBackdrop, 4);
        var all = new GluSpot.Windows.Island.Native.MARGINS { Left = -1, Right = -1, Top = -1, Bottom = -1 };
        GluSpot.Windows.Island.Native.DwmExtendFrameIntoClientArea(h, ref all);
        GluSpot.Windows.Island.Native.SetClassLongPtr(h, GluSpot.Windows.Island.Native.GCLP_HBRBACKGROUND,
            GluSpot.Windows.Island.Native.GetStockObject(GluSpot.Windows.Island.Native.BLACK_BRUSH));
        // As the island's: pixels XAML leaves undrawn keep the window's first white, so the whole window is drawn
        // over at alpha 1/255 and the desktop shows through the rounded corners.
        Outer.Background = new SolidColorBrush(global::Windows.UI.Color.FromArgb(1, 0, 0, 0));
        Canvas.SetZIndex(_rim, 10_000);
        Root.Children.Add(_rim);
        BuildLens();
        Root.SizeChanged += (_, _) => Shape();
        AppWindow.Changed += (_, e) => { if (e.DidPresenterChange || e.DidSizeChange) Shape(); };
        Ink.Changed += Shape;
        Glass.StyleChanged += Shape;
    }

    private SpriteVisual? _lens;
    private CompositionVisualSurface? _seen;
    private CompositionSurfaceBrush? _maskBrush;
    private static CompositionGraphicsDevice? _maskDevice;
    private global::Windows.Foundation.Size _maskDrawn;
    private double _maskScale;

    private void DrawMask()
    {
        if (_maskBrush is null || Root.ActualWidth < 1 || Root.ActualHeight < 1) return;
        var scale = Root.XamlRoot?.RasterizationScale ?? 1;
        var size = new global::Windows.Foundation.Size(Root.ActualWidth, Root.ActualHeight);
        if (size == _maskDrawn && scale == _maskScale) return;
        _maskDrawn = size;
        _maskScale = scale;
        try
        {
            var device = Microsoft.Graphics.Canvas.CanvasDevice.GetSharedDevice();
            _maskDevice ??= Microsoft.Graphics.Canvas.UI.Composition.CanvasComposition.CreateCompositionGraphicsDevice(_maskBrush.Compositor, device);
            var px = new global::Windows.Foundation.Size(Math.Ceiling(size.Width * scale), Math.Ceiling(size.Height * scale));
            var surface = _maskDevice.CreateDrawingSurface(px, Microsoft.Graphics.DirectX.DirectXPixelFormat.B8G8R8A8UIntNormalized,
                Microsoft.Graphics.DirectX.DirectXAlphaMode.Premultiplied);
            using (var ds = Microsoft.Graphics.Canvas.UI.Composition.CanvasComposition.CreateDrawingSession(surface,
                       new global::Windows.Foundation.Rect(0, 0, px.Width, px.Height), (float)(96 * scale)))
            {
                ds.Antialiasing = Microsoft.Graphics.Canvas.CanvasAntialiasing.Antialiased;
                ds.Clear(Colors.Transparent);
                var r = (float)WindowCorner;
                ds.FillRoundedRectangle(0, 0, (float)size.Width, (float)size.Height, r, r, Colors.White);
            }
            var old = _maskBrush.Surface as IDisposable;
            _maskBrush.Surface = surface;
            old?.Dispose();
        }
        catch (Exception e) { CrashLog.Write("window-mask", e); }
    }

    /// <summary>The window's content seen through its rounded corner: a surface of the content's visual under a mask
    /// drawn as a shape (anti-aliased; a geometric clip would cut stair-stepped corners).</summary>
    private void BuildLens()
    {
        var c = ElementCompositionPreview.GetElementVisual(Root).Compositor;
        _seen = c.CreateVisualSurface();
        _seen.SourceVisual = ElementCompositionPreview.GetElementVisual(Root);
        var content = c.CreateSurfaceBrush(_seen);
        content.Stretch = CompositionStretch.None;
        content.HorizontalAlignmentRatio = 0;
        content.VerticalAlignmentRatio = 0;
        // The mask is drawn by Win2D, anti-aliased (a shape visual rendered into a surface came out stair-stepped).
        _maskBrush = c.CreateSurfaceBrush();
        _maskBrush.Stretch = CompositionStretch.Fill;
        var masked = c.CreateMaskBrush();
        masked.Source = content;
        masked.Mask = _maskBrush;
        _lens = c.CreateSpriteVisual();
        _lens.Brush = masked;
        ElementCompositionPreview.SetElementChildVisual(Lens, _lens);
        void Fit()
        {
            var size = new System.Numerics.Vector2((float)Root.ActualWidth, (float)Root.ActualHeight);
            _seen.SourceSize = size;
            _lens.Size = size;
            DrawMask();
        }
        Root.SizeChanged += (_, _) => Fit();
        Fit();
    }

    private void Shape()
    {
        var square = IsFullScreen || AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Maximized };
        // 界面风格 Fluent: the window is Windows' own, its corner and border the system's (8, as every other window).
        var fluent = Glass.Fluent;
        var h = WinRT.Interop.WindowNative.GetWindowHandle(this);
        int border = fluent ? unchecked((int)0xFFFFFFFF) : unchecked((int)0xFFFFFFFE), corner = fluent ? 2 : 1;
        GluSpot.Windows.Island.Native.DwmSetWindowAttribute(h, 34, ref border, 4);
        GluSpot.Windows.Island.Native.DwmSetWindowAttribute(h, 33, ref corner, 4);
        var r = (float)(square || fluent ? 0 : WindowCorner);
        Frame.CornerRadius = new CornerRadius(r);
        // Rounded, the content shows through the lens; square (maximized, full screen, Fluent) it shows itself.
        var lens = r > 0 && _lens is not null;
        if (_lens is not null) _lens.IsVisible = lens;
        Frame.Opacity = lens ? 0.004 : 1;
        TopRow(!fluent);
        _rim.RadiusX = _rim.RadiusY = r;
        _rim.Stroke = new SolidColorBrush(square || fluent ? Colors.Transparent : Ink.Dark ? global::Windows.UI.Color.FromArgb(40, 255, 255, 255) : global::Windows.UI.Color.FromArgb(30, 0, 0, 0));
    }

    /// <summary>Development only (<c>--corner-probe</c>): the colour in the window's very corner through the ways the
    /// window changes, then the desktop's own colour there (window hidden): a see-through corner matches it.</summary>
    private struct Rect4 { public int L, T, R, B; }
    [System.Runtime.InteropServices.DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(nint h, int attr, out Rect4 r, int size);

    public async Task CornerProbeAsync()
    {
        await Task.Delay(3000);
        var h = WinRT.Interop.WindowNative.GetWindowHandle(this);
        string Px(int x, int y) => GluSpot.Windows.Island.ScreenSampler.Grab(x, y, 1, 1) is { } b ? $"{b[2]},{b[1]},{b[0]}" : "?";
        async Task<string> Sample()
        {
            await Task.Delay(900);
            DwmGetWindowAttribute(h, 9, out var r, 16);
            return $"bounds {r.L},{r.T} {r.R - r.L}x{r.B - r.T}: TL {Px(r.L + 2, r.T + 2)} TR {Px(r.R - 3, r.T + 2)} BL {Px(r.L + 2, r.B - 3)} BR {Px(r.R - 3, r.B - 3)}";
        }
        var steps = new (string Name, Action Do)[]
        {
            ("now", () => { }),
            ("grown", () => AppWindow.Resize(new global::Windows.Graphics.SizeInt32(AppWindow.Size.Width + 200, AppWindow.Size.Height + 120))),
            ("player open", OpenPlayer),
            ("player closed", ClosePlayer),
            ("maximize", () => (AppWindow.Presenter as OverlappedPresenter)?.Maximize()),
            ("restore", () => (AppWindow.Presenter as OverlappedPresenter)?.Restore()),
            ("full screen", ToggleFullScreen),
            ("window again", ToggleFullScreen),
            ("fluent", () => Glass.Fluent = true),
            ("glass", () => Glass.Fluent = false),
        };
        foreach (var (name, act) in steps)
        {
            act();
            CrashLog.Write("corner-probe", $"{name}: window {await Sample()}");
        }
        AppWindow.Hide();
        CrashLog.Write("corner-probe", $"desktop {await Sample()}");
        AppWindow.Show();
    }

    public bool IsFullScreen => AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen;

    public event Action? FullScreenChanged;

    /// <summary>The window key: full screen and back to the window.</summary>
    public void ToggleFullScreen()
    {
        if (IsFullScreen)
        {
            AppWindow.SetPresenter(AppWindowPresenterKind.Overlapped);
            Popup();
        }
        else AppWindow.SetPresenter(AppWindowPresenterKind.FullScreen);
        FullScreenChanged?.Invoke();
        _ui.TryEnqueue(DispatcherQueuePriority.Low, Passthrough);
    }

    /// <summary>变为灵动岛: the window steps aside and the island takes over.</summary>
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern nint GetForegroundWindow();
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint hwnd, nint pid);
    [System.Runtime.InteropServices.DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool AttachThreadInput(uint from, uint to, bool attach);
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool BringWindowToTop(nint hwnd);
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool SetForegroundWindow(nint hwnd);

    /// <summary>Back from the island or the tray: shown, on top of the other windows and with the keyboard. The island
    /// and the tray never hold the foreground themselves, so Windows would only flash the taskbar button; joining the
    /// foreground window's input for a moment lets the window come forward, as a click on it would.</summary>
    public void BringToFront()
    {
        AppWindow.Show(true);
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } p) p.Restore(true);
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
        var front = GetForegroundWindow();
        uint theirs = front == 0 ? 0 : GetWindowThreadProcessId(front, 0), ours = GetCurrentThreadId();
        var joined = theirs != 0 && theirs != ours && AttachThreadInput(theirs, ours, true);
        try
        {
            AppWindow.MoveInZOrderAtTop();
            BringWindowToTop(hwnd);
            SetForegroundWindow(hwnd);
            Activate();
        }
        finally
        {
            if (joined) AttachThreadInput(theirs, ours, false);
        }
    }

    /// <summary>最小化 is the island: the window leaves the screen and the taskbar; the tray icon and the island bring it
    /// back. A minimised window is put back to normal first, so it comes back as it was.</summary>
    public void ShrinkToIsland()
    {
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } p) p.Restore(false);
        AppWindow.Hide();
        IslandWindow.Instance?.Refresh();
    }

    // Tabs and panes (MacShellState): what each tab has opened; the last one is in the right pane.

    private List<Route> Path => _paths.TryGetValue(_tab, out var p) ? p : _paths[_tab] = [];

    private FrameworkElement TabPage(int i) => _tabPages[i] ??= i switch
    {
        0 => new HomePage(),
        1 => new ListsPage(),
        2 => Searching(),
        _ => new MePage(),
    };

    private SearchPage Searching()
    {
        var page = new SearchPage();
        page.Attach(_tabs.DockField);
        page.DockChanged += on => _tabs.Dock(on && _tab == 2 && !Player.IsOpen, page.Text);
        return page;
    }

    /// <summary>The player page is up (the artist header's videos wait under it).</summary>
    public bool PlayerShown => Player.IsOpen;

    public void SelectTab(int i)
    {
        // Re-selecting the current tab returns to its top.
        if (i == _tab && Path.Count > 0) Path.Clear();
        var moved = i != _tab;
        _tab = i;
        _tabs.Index = i;
        Show();
        // The new tab's page rises into place.
        if (moved && LeftHost.Children.Count > 0) Motion.Arrive(LeftHost.Children[0], 0, 18, Motion.Snappy, 220);
        // The search field stays up in the bar while the search page is scrolled past it, and only on that tab.
        var search = _tabPages[2] as SearchPage;
        _tabs.Dock(i == 2 && search?.Docked == true, search?.Text ?? "");
        if (i == 2) search?.FocusField();
    }

    /// <summary>Below this width the window is laid out as the phone in portrait (desktop spec § 2: "a landscape Android
    /// GluSpot" — narrowed, it is the phone again).</summary>
    public const double PhoneBelow = 760;
    private bool _phone;

    /// <summary>Phone: the tab bar and the play bar go to the bottom (the play bar over the tabs), the window keys stay at
    /// the top right, and an opened page takes the whole width instead of the right pane.</summary>
    private void Arrange(double width)
    {
        var phone = width < PhoneBelow;
        if (phone == _phone) return;
        _phone = phone;
        TopBar.Children.Remove(TabsSlot);
        BarHost.Children.Remove(BarSlot);
        BottomBars.Children.Remove(BarSlot);
        BottomBars.Children.Remove(TabsSlot);
        if (phone)
        {
            BottomBars.Children.Add(BarSlot);
            BottomBars.Children.Add(TabsSlot);
            BarSlot.Width = double.NaN;
            BarSlot.HorizontalAlignment = HorizontalAlignment.Stretch;
        }
        else
        {
            TopBar.Children.Insert(1, TabsSlot);
            BarHost.Children.Add(BarSlot);
            BarSlot.HorizontalAlignment = HorizontalAlignment.Left;
            BarSlot.Width = Math.Min(560, BarHost.ActualWidth);
        }
        _tabs.Phone(phone);
        _bar.Phone(phone);
        BottomBars.Visibility = phone ? Visibility.Visible : Visibility.Collapsed;
        // The pages end above the bars, so their last rows can be reached.
        Panes.Margin = new Thickness(0, 0, 0, phone ? 64 + 56 + 10 + 12 : 0);
        if (LeftHost.Children.Count > 0) Show();
        Passthrough();
    }

    /// <summary>Opens a page: from the left pane it replaces the right one; from the right it moves that one left.</summary>
    public void Open(Route r)
    {
        if (Player.IsOpen) ClosePlayer();
        if (Path.Count > 0 && Path[^1].Key == r.Key) return;
        if (_pointer == Pane.Left && Path.Count > 0) Path[^1] = r;
        else Path.Add(r);
        Show();
    }

    public void Back()
    {
        if (Path.Count == 0) return;
        Path.RemoveAt(Path.Count - 1);
        Show();
    }

    /// <summary>The panes for the path (MacPanes): the left changes at once; the right pane, whenever it becomes another
    /// page, comes in from 60 to the right, fading up, while the one it replaces fades where it was, both on
    /// .compose(0.9, 320).</summary>
    private void Show()
    {
        var path = Path;
        var n = path.Count;
        // A page already in place stays put: taking it out and back in re-laid its whole grid or list.
        var left = n >= 2 ? path[n - 2].Build(Pane.Left) : TabPage(_tab);
        if (LeftHost.Children.Count != 1 || LeftHost.Children[0] != left)
        {
            Detach(LeftHost);
            LeftHost.Children.Add(left);
        }
        var key = n >= 1 ? path[^1].Key : null;
        // The phone's navigation: a page opened slides in over the whole width while the one under it drifts a third
        // to the left; back slides it out to the right and the one under comes back from the left.
        var pop = _shownTab == _tab && n < _shownCount;
        var w = (float)Math.Max(1, Panes.ActualWidth);
        var push = Spring.Compose(0.92, 260);
        if (key != _rightKey && RightHost.Children.Count > 0 && RightHost.Children[0] is FrameworkElement old)
        {
            if (_phone && pop) SlideAway(old, w);
            else if (_phone) Leave(old, -w * 0.3f, true);
            else Fade(old);
        }
        if (_phone && pop && n == 0 && LeftHost.Children.Count > 0)
        {
            Under = false;
            Motion.Arrive(LeftHost.Children[0], -w * 0.3f, 0, push, 120);
        }
        var shownBefore = _shownTab == _tab ? _shownCount : 0;
        _shownTab = _tab;
        _shownCount = n;
        if (key != _rightKey || n == 0)
            foreach (var c in RightHost.Children.ToList()) if (c != _leaving) RightHost.Children.Remove(c);
        _covering++;
        if (n >= 1 && _phone)
        {
            // The phone pushes: the opened page alone, over the one under it, which drifts left and goes; Esc / back returns.
            LeftColumn.Width = new GridLength(1, GridUnitType.Star);
            DividerColumn.Width = new GridLength(0);
            RightColumn.Width = new GridLength(0);
            Grid.SetColumn(RightHost, 0);
            Grid.SetColumnSpan(RightHost, 3);
            Divider.Visibility = Visibility.Collapsed;
            if (!pop && shownBefore == 0 && n == 1 && !Under && LeftHost.Children.Count > 0 && key != _rightKey)
            {
                var under = (UIElement)LeftHost.Children[0];
                var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
                var drift = c.CreateVector3KeyFrameAnimation();
                drift.Target = "Translation";
                drift.InsertKeyFrame(1, new Vector3(-w * 0.3f, 0, 0), c.CreateCubicBezierEasingFunction(new Vector2(0.25f, 0.1f), new Vector2(0.25f, 1)));
                drift.Duration = TimeSpan.FromMilliseconds(300);
                under.StartAnimation(drift);
                Motion.FadeOut(under, 260);
                var token = _covering;
                var hide = _ui.CreateTimer();
                hide.Interval = TimeSpan.FromMilliseconds(320);
                hide.IsRepeating = false;
                hide.Tick += (_, _) => { if (token == _covering) Under = true; };
                hide.Start();
            }
            else Under = true;
            if (key != _rightKey)
            {
                var page = path[^1].Build(Pane.Right);
                // Under the page sliding away.
                RightHost.Children.Insert(0, page);
                if (pop) Motion.Arrive(page, -w * 0.3f, 0, push, 120);
                else Motion.Arrive(page, w, 0, push, 90);
            }
        }
        else if (n >= 1)
        {
            Uncover();
            Grid.SetColumn(RightHost, 2);
            Grid.SetColumnSpan(RightHost, 1);
            LeftColumn.Width = new GridLength(44, GridUnitType.Star);
            DividerColumn.Width = new GridLength(1);
            RightColumn.Width = new GridLength(56, GridUnitType.Star);
            Divider.Visibility = Visibility.Visible;
            if (key != _rightKey)
            {
                var page = path[^1].Build(Pane.Right);
                RightHost.Children.Add(page);
                Motion.Arrive(page, 60, 0, Spring.Compose(0.9, 320), 260);
            }
        }
        else
        {
            if (!(_phone && pop)) Uncover();
            // The page sliding away keeps the whole width until it is gone.
            if (_leaving is null)
            {
                Grid.SetColumn(RightHost, 2);
                Grid.SetColumnSpan(RightHost, 1);
            }
            LeftColumn.Width = new GridLength(1, GridUnitType.Star);
            DividerColumn.Width = new GridLength(0);
            RightColumn.Width = new GridLength(0);
            Divider.Visibility = Visibility.Collapsed;
        }
        _rightKey = key;
    }

    private static void Detach(Panel host) => host.Children.Clear();

    /// <summary>The page under, shown again without the phone's back slide (a wider window, another way back): put
    /// where it belongs and fully visible, whatever drift it was left in.</summary>
    private void Uncover()
    {
        var was = Under;
        Under = false;
        if (!was || LeftHost.Children.Count == 0) return;
        var e = (UIElement)LeftHost.Children[0];
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var place = c.CreateVector3KeyFrameAnimation();
        place.Target = "Translation";
        place.InsertKeyFrame(1, Vector3.Zero);
        place.Duration = TimeSpan.FromMilliseconds(1);
        e.StartAnimation(place);
        Motion.FadeIn(e, 160);
    }

    private FrameworkElement? _leaving;

    /// <summary>The page under the phone's opened one: kept laid out but unseen and untouchable, so it comes back at once
    /// (collapsed, it had to lay itself out again first, holding the back slide up).</summary>
    private bool Under
    {
        get => LeftHost.Opacity == 0;
        set
        {
            LeftHost.Opacity = value ? 0 : 1;
            LeftHost.IsHitTestVisible = !value;
        }
    }

    /// <summary>The phone's back: the page slides out to the right where it is (moving a long page elsewhere first
    /// would lay it all out again and hold the slide back), then goes.</summary>
    private void SlideAway(FrameworkElement page, float w)
    {
        if (_leaving is { } earlier) RightHost.Children.Remove(earlier);
        _leaving = page;
        page.IsHitTestVisible = false;
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var slide = c.CreateVector3KeyFrameAnimation();
        slide.Target = "Translation";
        slide.InsertKeyFrame(1, new Vector3(w, 0, 0), c.CreateCubicBezierEasingFunction(new Vector2(0.25f, 0.1f), new Vector2(0.25f, 1)));
        slide.Duration = TimeSpan.FromMilliseconds(300);
        page.StartAnimation(slide);
        var gone = _ui.CreateTimer();
        gone.Interval = TimeSpan.FromMilliseconds(320);
        gone.IsRepeating = false;
        gone.Tick += (_, _) =>
        {
            RightHost.Children.Remove(page);
            if (_leaving != page) return;
            _leaving = null;
            if (Path.Count == 0 || !_phone)
            {
                Grid.SetColumn(RightHost, 2);
                Grid.SetColumnSpan(RightHost, 1);
            }
        };
        gone.Start();
    }

    private int _shownTab = -1;
    /// <summary>Counts pane changes, so a late "hide the page under" does not undo a back that came first.</summary>
    private int _covering;
    private int _shownCount;

    /// <summary>The phone's leaving page: slides by <paramref name="dx"/> where it was (out to the right on back, a third to
    /// the left under a page opened over it, fading then).</summary>
    private void Leave(FrameworkElement page, float dx, bool fade)
    {
        var at = RightHost.TransformToVisual(Ghosts).TransformPoint(default);
        var w = RightHost.ActualWidth;
        var h = RightHost.ActualHeight;
        RightHost.Children.Remove(page);
        if (w <= 0 || h <= 0) return;
        page.Width = w;
        page.Height = h;
        Canvas.SetLeft(page, at.X);
        Canvas.SetTop(page, at.Y);
        Ghosts.Children.Add(page);
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.25f, 0.1f), new Vector2(0.25f, 1));
        var slide = c.CreateVector3KeyFrameAnimation();
        slide.Target = "Translation";
        slide.InsertKeyFrame(0, Vector3.Zero);
        slide.InsertKeyFrame(1, new Vector3(dx, 0, 0), ease);
        slide.Duration = TimeSpan.FromMilliseconds(300);
        page.StartAnimation(slide);
        if (fade) Motion.FadeOut(page, 240);
        var gone = _ui.CreateTimer();
        gone.Interval = TimeSpan.FromMilliseconds(320);
        gone.IsRepeating = false;
        gone.Tick += (_, _) => Ghosts.Children.Remove(page);
        gone.Start();
    }

    private string? _rightKey;

    /// <summary>The right pane's page leaves by fading where it was (the Mac's removal: .opacity).</summary>
    private void Fade(FrameworkElement page)
    {
        var at = RightHost.TransformToVisual(Ghosts).TransformPoint(default);
        var w = RightHost.ActualWidth;
        var h = RightHost.ActualHeight;
        RightHost.Children.Remove(page);
        if (w <= 0 || h <= 0) return;
        page.Width = w;
        page.Height = h;
        Canvas.SetLeft(page, at.X);
        Canvas.SetTop(page, at.Y);
        Ghosts.Children.Add(page);
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var fade = c.CreateScalarKeyFrameAnimation();
        fade.Target = "Opacity";
        fade.InsertKeyFrame(1, 0, c.CreateCubicBezierEasingFunction(new Vector2(0.3f, 0), new Vector2(0.4f, 1)));
        fade.Duration = TimeSpan.FromMilliseconds(220);
        page.StartAnimation(fade);
        var gone = _ui.CreateTimer();
        gone.Interval = TimeSpan.FromMilliseconds(260);
        gone.IsRepeating = false;
        gone.Tick += (_, _) => Ghosts.Children.Remove(page);
        gone.Start();
    }

    // Player page: comes down from the top of the window; Esc, the chevron or Ctrl+Shift+P closes it.

    /// <summary>The top strip is the window's title bar, dragged by the system itself (snapping, double-click and all):
    /// the strip, the gaps and the capsules' own edges. Only what takes a click is cut out of it, so most of a capsule
    /// drags too.</summary>
    /// <summary>The last pass-through rects (physical pixels in the window), for the walk-through's check.</summary>
    private List<global::Windows.Graphics.RectInt32> _passed = [];
    /// <summary>The element that drags the window now (the library's top or the player's).</summary>
    private FrameworkElement? _caption;

    private void Passthrough()
    {
        if (Content.XamlRoot is not { } root) return;
        var scale = root.RasterizationScale;
        var rects = new List<global::Windows.Graphics.RectInt32>();
        var hits = Player.IsOpen ? Player.Hits : _tabs.Hits.Concat(_bar.Hits).Concat(_keys.Hits);
        foreach (var e in hits)
        {
            // Inside something collapsed (the play bar with nothing to play) it keeps its last size: it must not take
            // the top of the window from the drag.
            if (!Shown(e) || e.ActualWidth <= 0 || e.XamlRoot is null) continue;
            // The player page's keys are measured against the page, not the window: while it slides in it is moved
            // off by its own height, and rects taken then left its close key under the caption (no click reached it).
            // Bounds, not a point and the size: the player page's keys are drawn scaled in a large window.
            var own = new global::Windows.Foundation.Rect(0, 0, e.ActualWidth, e.ActualHeight);
            var at = Player.IsOpen ? e.TransformToVisual(Player).TransformBounds(own) : e.TransformToVisual(null).TransformBounds(own);
            if (Player.IsOpen) { at.X += Player.ActualOffset.X; at.Y += Player.ActualOffset.Y; }
            rects.Add(new global::Windows.Graphics.RectInt32((int)Math.Floor(at.X * scale), (int)Math.Floor(at.Y * scale),
                (int)Math.Ceiling(at.Width * scale), (int)Math.Ceiling(at.Height * scale)));
        }
        _passed = rects;
        var source = Microsoft.UI.Input.InputNonClientPointerSource.GetForWindowId(AppWindow.Id);
        // The window is a popup without a title bar (MainWindow.Frame): SetTitleBar alone left the top undraggable
        // at times, so the drag area is given as the caption itself, the keys on it passing through.
        if (_caption is { ActualWidth: > 0, XamlRoot: not null } c)
        {
            // Bounds: the player page's drag strip is drawn scaled in a large window.
            var o = c.TransformToVisual(null).TransformBounds(new global::Windows.Foundation.Rect(0, 0, c.ActualWidth, c.ActualHeight));
            int x = Math.Max(0, (int)Math.Floor(o.X * scale)), y = Math.Max(0, (int)Math.Floor(o.Y * scale));
            source.SetRegionRects(Microsoft.UI.Input.NonClientRegionKind.Caption,
                [new global::Windows.Graphics.RectInt32(x, y, (int)Math.Ceiling(o.Width * scale), (int)Math.Ceiling(o.Height * scale))]);
        }
        source.SetRegionRects(Microsoft.UI.Input.NonClientRegionKind.Passthrough, rects.ToArray());
    }

    private static bool Shown(DependencyObject? e)
    {
        for (; e is not null; e = Microsoft.UI.Xaml.Media.VisualTreeHelper.GetParent(e))
            if (e is UIElement { Visibility: not Visibility.Visible }) return false;
        return true;
    }

    public void OpenPlayer()
    {
        if (Player.IsOpen) return;
        // Wide: down from the top. The phone: up from the play bar at the bottom.
        Player.Translation = new Vector3(0, (_phone ? 1 : -1) * (float)Root.ActualHeight, 0);
        Player.Opacity = 0;
        Player.Visibility = Visibility.Visible;
        Player.Opened();
        _bar.Covered(true);
        SetTitleBar(Player.DragRegion);
        _caption = (FrameworkElement)Player.DragRegion;
        Passthrough();
        _ui.TryEnqueue(DispatcherQueuePriority.Low, () =>
        {
            Player.Opacity = 1;
            Motion.To(Player, "Translation", Vector3.Zero, Motion.Sheet);
        });
    }

    public void ClosePlayer()
    {
        if (!Player.IsOpen) return;
        Player.Closed();
        _bar.Covered(false);
        // It slides away whole (it used to vanish at once, the slide unseen) and is hidden once out of sight.
        Motion.To(Player, "Translation", new Vector3(0, (_phone ? 1 : -1) * (float)Root.ActualHeight, 0), Motion.Sheet);
        SetTitleBar(DragRegion);
        _caption = DragRegion;
        Passthrough();
        var hide = _ui.CreateTimer();
        hide.Interval = TimeSpan.FromMilliseconds(560);
        hide.IsRepeating = false;
        hide.Tick += (_, _) => { if (!Player.IsOpen) Player.Visibility = Visibility.Collapsed; };
        hide.Start();
    }

    private void OnPlayerCloseRequested(object? sender, EventArgs e) => ClosePlayer();

    // Keyboard (desktop spec section 4, Windows column).

    private void OnRootKeyDown(object sender, KeyRoutedEventArgs e)
    {
        var ctrl = Down(VirtualKey.Control);
        var shift = Down(VirtualKey.Shift);
        var alt = Down(VirtualKey.Menu);
        var typing = FocusManager.GetFocusedElement(Content.XamlRoot) is TextBox or AutoSuggestBox or PasswordBox;
        switch (e.Key)
        {
            case VirtualKey.Space when !ctrl && !alt && !typing:
                App.Playback.TogglePause();
                break;
            case VirtualKey.Right when ctrl && alt:
                App.Playback.SeekBy(TimeSpan.FromSeconds(10));
                break;
            case VirtualKey.Left when ctrl && alt:
                App.Playback.SeekBy(TimeSpan.FromSeconds(-10));
                break;
            case VirtualKey.Right when ctrl && !typing:
                _ = App.Playback.NextAsync();
                break;
            case VirtualKey.Left when ctrl && !typing:
                _ = App.Playback.PreviousAsync();
                break;
            case VirtualKey.L when ctrl && shift:
                _ = App.ToggleLikeAsync();
                break;
            case VirtualKey.P when ctrl && shift:
                if (Player.IsOpen) ClosePlayer(); else if (App.Playback.Current is not null) OpenPlayer();
                break;
            case VirtualKey.Tab when Player.IsOpen && !ctrl:
                Player.NextLayout();
                break;
            case VirtualKey.F when ctrl:
                if (Player.IsOpen) ClosePlayer();
                SelectTab(2);
                break;
            case >= VirtualKey.Number1 and <= VirtualKey.Number4 when ctrl:
                if (Player.IsOpen) ClosePlayer();
                SelectTab(e.Key - VirtualKey.Number1);
                break;
            case VirtualKey.F11:
                ToggleFullScreen();
                break;
            case VirtualKey.Escape:
                if (IsFullScreen) ToggleFullScreen();
                else if (Player.IsOpen) ClosePlayer();
                else if (Path.Count > 0) Back();
                else return;
                break;
            default:
                return;
        }
        e.Handled = true;
    }

    private static bool Down(VirtualKey key) =>
        Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down);

    /// <summary>歌手：… from a song's menu: 搜索 with that name.</summary>
    public void SearchFor(string text)
    {
        SelectTab(2);
        (_tabPages[2] as SearchPage)?.Query(text);
    }

    // Account

    private async Task RefreshAccountAsync()
    {
        try
        {
            App.Account = App.Netease.Client.LoggedIn ? await App.Netease.AccountAsync() : null;
            // A session that answers once without its profile (seen at start) is asked again before showing 未登录.
            if (App.Account is null && App.Netease.Client.LoggedIn)
            {
                await Task.Delay(1500);
                App.Account = await App.Netease.AccountAsync();
            }
            App.Liked = App.Account is { } a ? await App.Netease.LikedIdsAsync(a.UserId) : [];
        }
        catch (NcmException e)
        {
            ShowError(e.Message);
        }
        catch (Exception e)
        {
            // This runs from the Loaded handler (async void): anything escaping here ends the process without a trace,
            // so keep the window up and leave the details in crash.log.
            CrashLog.Write("account", e);
            ShowError("加载账号内容失败");
        }
        AccountChanged();
    }

    private void AccountChanged()
    {
        (_tabPages[0] as HomePage)?.Reload();
        (_tabPages[1] as ListsPage)?.Reload();
        (_tabPages[3] as MePage)?.Build();
        if (_tabPages[0] is null) _ui.TryEnqueue(() => (_tabPages[0] as HomePage)?.Reload());
    }

    /// <summary>QR sign-in in a sheet (MacLoginSheet): scan with the phone app.</summary>
    public async void Login()
    {
        var qr = new Image { Width = 204, Height = 204 };
        var box = new Grid { Width = 232, Height = 232, CornerRadius = new CornerRadius(18), Background = new SolidColorBrush(Colors.White), HorizontalAlignment = HorizontalAlignment.Center };
        var loader = new CatLoader { Width = 90, Height = 90 };
        box.Children.Add(loader);
        box.Children.Add(qr);
        var text = Ui.Text("正在获取二维码…", 14, null, Ink.Secondary, 2);
        text.HorizontalAlignment = HorizontalAlignment.Center;
        text.TextAlignment = TextAlignment.Center;
        var col = new StackPanel { Spacing = 18, Width = 284 };
        col.Children.Add(box);
        col.Children.Add(text);
        var dialog = new ContentDialog { XamlRoot = Root.XamlRoot, Title = "登录网易云音乐", Content = col, CloseButtonText = "关闭", RequestedTheme = Root.ActualTheme };
        var cts = new CancellationTokenSource();
        dialog.Closed += (_, _) => cts.Cancel();
        _ = dialog.ShowAsync();
        try
        {
            var key = await App.Netease.QrKeyAsync(cts.Token);
            qr.Source = await QrBitmapAsync(NeteaseApi.QrUrl(key));
            loader.Visibility = Visibility.Collapsed;
            text.Text = "用网易云音乐 App 扫码登录";
            while (!cts.IsCancellationRequested)
            {
                await Task.Delay(2000, cts.Token);
                switch (await App.Netease.QrCheckAsync(key, cts.Token))
                {
                    case QrState.Scanned:
                        text.Text = "已扫码，请在手机上确认";
                        break;
                    case QrState.Expired:
                        text.Text = "二维码已过期，关闭后再点登录";
                        qr.Opacity = 0.3;
                        return;
                    case QrState.Confirmed:
                        text.Text = "登录成功";
                        await RefreshAccountAsync();
                        dialog.Hide();
                        return;
                }
            }
        }
        catch (OperationCanceledException) { }
        catch (NcmException ex) { text.Text = ex.Message; }
    }

    /// <summary>QQ 音乐 or 哔哩哔哩 sign-in, in the same sheet as NetEase's: scan with that platform's phone app.</summary>
    public async void LoginOther(string platform)
    {
        var qq = platform == "qq";
        var name = qq ? "QQ 音乐" : "哔哩哔哩";
        var qr = new Image { Width = 204, Height = 204 };
        var box = new Grid { Width = 232, Height = 232, CornerRadius = new CornerRadius(18), Background = new SolidColorBrush(Colors.White), HorizontalAlignment = HorizontalAlignment.Center };
        var loader = new CatLoader { Width = 90, Height = 90 };
        box.Children.Add(loader);
        box.Children.Add(qr);
        var text = Ui.Text("正在获取二维码…", 14, null, Ink.Secondary, 2);
        text.HorizontalAlignment = HorizontalAlignment.Center;
        text.TextAlignment = TextAlignment.Center;
        var col = new StackPanel { Spacing = 18, Width = 284 };
        col.Children.Add(box);
        col.Children.Add(text);
        var dialog = new ContentDialog { XamlRoot = Root.XamlRoot, Title = "登录" + name, Content = col, CloseButtonText = "关闭", RequestedTheme = Root.ActualTheme };
        var cts = new CancellationTokenSource();
        dialog.Closed += (_, _) => cts.Cancel();
        _ = dialog.ShowAsync();
        void Expired(string why)
        {
            text.Text = why;
            qr.Opacity = 0.3;
            loader.Visibility = Visibility.Collapsed;
        }
        async Task Done()
        {
            text.Text = "登录成功";
            await App.LoadAccountsAsync();
            dialog.Hide();
        }
        try
        {
            if (qq)
            {
                await App.Qq.LoginAsync(e =>
                {
                    var t = new TaskCompletionSource();
                    _ui.TryEnqueue(async () =>
                    {
                        switch (e)
                        {
                            case QqLoginEvent.Code c:
                                qr.Source = await PngBitmapAsync(c.Png);
                                loader.Visibility = Visibility.Collapsed;
                                text.Text = "用 QQ 音乐 App 扫码登录";
                                break;
                            case QqLoginEvent.Scanned: text.Text = "已扫码，请在手机上确认"; break;
                            case QqLoginEvent.Done: await Done(); break;
                            case QqLoginEvent.Failed f: Expired(f.Why + "，关闭后再点登录"); break;
                        }
                        t.TrySetResult();
                    });
                    return t.Task;
                }, cts.Token);
                return;
            }
            var (url, key) = await App.Bili.QrStartAsync(cts.Token);
            qr.Source = await QrBitmapAsync(url);
            loader.Visibility = Visibility.Collapsed;
            text.Text = "用哔哩哔哩 App 扫码登录";
            while (!cts.IsCancellationRequested)
            {
                await Task.Delay(2000, cts.Token);
                QrState state;
                try { state = await App.Bili.QrPollAsync(key, cts.Token); }
                catch (Exception e) when (e is HttpRequestException or System.Text.Json.JsonException) { continue; }
                switch (state)
                {
                    case QrState.Scanned: text.Text = "已扫码，请在手机上确认"; break;
                    case QrState.Expired: Expired("二维码已过期，关闭后再点登录"); return;
                    case QrState.Confirmed: await Done(); return;
                }
            }
        }
        catch (OperationCanceledException) { }
        catch (NcmException ex) { Expired(ex.Message); }
    }

    public void LogoutOther(string platform)
    {
        if (platform == "qq") { App.Qq.Logout(); App.QqAccount = null; }
        else { App.Bili.Logout(); App.BiliAccount = null; }
        App.RaiseAccountsChanged();
    }

    private static async Task<BitmapImage> PngBitmapAsync(byte[] png)
    {
        using var stream = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
        {
            writer.WriteBytes(png);
            await writer.StoreAsync();
            await writer.FlushAsync();
        }
        var bitmap = new BitmapImage();
        await bitmap.SetSourceAsync(stream);
        return bitmap;
    }

    public void Logout()
    {
        App.Netease.Client.ClearSession();
        App.Account = null;
        App.Liked = [];
        AccountChanged();
    }

    private static async Task<BitmapImage> QrBitmapAsync(string text)
    {
        using var generator = new QRCodeGenerator();
        using var data = generator.CreateQrCode(text, QRCodeGenerator.ECCLevel.M);
        var png = new PngByteQRCode(data).GetGraphic(12);
        using var stream = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
        {
            writer.WriteBytes(png);
            await writer.StoreAsync();
            await writer.FlushAsync();
        }
        var bitmap = new BitmapImage();
        await bitmap.SetSourceAsync(stream);
        return bitmap;
    }

    /// <summary>Notices and errors, for a few seconds at the bottom in a glass capsule (MacToast).</summary>
    public void ShowError(string message)
    {
        Toast.Children.Clear();
        var t = Ui.Text(message, 13, FontWeights.Medium, null, 3);
        t.TextAlignment = TextAlignment.Center;
        var inner = new Grid { Padding = new Thickness(16, 10, 16, 10) };
        inner.Children.Add(t);
        Toast.Children.Add(Glass.Make(inner, 20));
        Toast.Opacity = 1;
        _toastTimer?.Stop();
        _toastTimer = _ui.CreateTimer();
        _toastTimer.Interval = TimeSpan.FromSeconds(3.2);
        _toastTimer.IsRepeating = false;
        _toastTimer.Tick += (_, _) => Toast.Opacity = 0;
        _toastTimer.Start();
    }

    // CI's walk-through: every tab, an opened list, search, the player page and its layouts; each photographed into
    // %LOCALAPPDATA%\GluSpot\shots. A crash fails the run.

    private async Task SmokeAsync()
    {
        var shots = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GluSpot", "shots");
        Directory.CreateDirectory(shots);
        var n = 50;
        void Shot(string name)
        {
            try
            {
                var pos = AppWindow.Position;
                var size = AppWindow.Size;
                if (ScreenSampler.Grab(pos.X, pos.Y, size.Width, size.Height) is { } px)
                    PngFile.Write(System.IO.Path.Combine(shots, $"{n++:00}-main-{name}.png"), px, size.Width, size.Height);
            }
            catch (Exception e) { CrashLog.Write("shot", e); }
        }
        AppWindow.Move(new global::Windows.Graphics.PointInt32(40, 20));
        try
        {
            var songs = await App.Netease.SearchAsync("周杰伦");
            if (songs.Count > 0)
            {
                await App.Playback.PlayAsync(songs, 0);
                App.Playback.TogglePause();
            }
        }
        catch (Exception e) { CrashLog.Write("smoke search", e); }
        await Task.Delay(2500);
        Shot("home");
        if (_tabPages[0] is HomePage home)
        {
            home.SmokeEdit(true);
            await Task.Delay(900);
            Shot("home-edit");
            home.SmokeEdit(false);
            await Task.Delay(500);
        }
        SelectTab(1);
        await Task.Delay(1200);
        Shot("lists");
        if (_tabPages[1] is ListsPage lists)
        {
            lists.SmokeMenu(true);
            await Task.Delay(700);
            Shot("lists-menu");
            lists.SmokeMenu(false);
            await Task.Delay(300);
        }
        SelectTab(2);
        SearchFor("晴天");
        await Task.Delay(3000);
        Shot("search");
        SelectTab(3);
        await Task.Delay(1200);
        Shot("me");
        SelectTab(0);
        _pointer = null;
        Open(ListPages.Playlist(new Playlist("3778678", "热歌榜", "", 0, false)));
        await Task.Delay(4000);
        Shot("list-pane");
        Back();
        Open(ChartsPage.Songs());
        await Task.Delay(6000);
        Shot("charts-songs");
        Back();
        Open(ChartsPage.Artists());
        await Task.Delay(6000);
        Shot("charts-artists");
        Back();
        Open(ImportPage.Open());
        await Task.Delay(1500);
        Shot("import");
        Back();
        {
            // 向下展开: a shelf opened downwards shows all its rows (it was stuck at one clipped row).
            var keep = HomeStore.All.ToList();
            HomeStore.Save(keep.Select(x => x.Kind == GluSpot.Core.Library.HomeKind.Recent ? x with { Layout = "grid" } : x).ToList(), notify: true);
            await Task.Delay(1500);
            Shot("home-grid");
            HomeStore.Save(keep, notify: true);
            await Task.Delay(500);
        }
        try
        {
            var outs = await GluSpot.Windows.PlaybackService.OutputsAsync();
            CrashLog.Write("smoke", $"outputs {outs.Count}: {string.Join(" | ", outs.Select(o => o.Name))}");
        }
        catch (Exception e) { CrashLog.Write("smoke outputs", e); }
        OpenPlayer();
        await Task.Delay(800);
        Shot("player");
        // The same pages in 界面风格 Fluent, for comparing.
        Glass.Fluent = true;
        await Task.Delay(400);
        Shot("fluent-player");
        ClosePlayer();
        SelectTab(2);
        await Task.Delay(1500);
        Shot("fluent-search");
        SelectTab(3);
        await Task.Delay(1000);
        Shot("fluent-me");
        SelectTab(0);
        await Task.Delay(1000);
        Shot("fluent-home");
        Glass.Fluent = false;
        OpenPlayer();
        await Task.Delay(800);
        {
            // The player's close key must take clicks once the page has slid in (its rect inside the window).
            var k = Content.XamlRoot!.RasterizationScale;
            var cx = (int)(45 * k);
            var cy = (int)(34 * k);
            var hit = _passed.Any(r => cx >= r.X && cx < r.X + r.Width && cy >= r.Y && cy < r.Y + r.Height);
            CrashLog.Write("smoke", $"player close key passes clicks: {hit} ({string.Join("; ", _passed.Select(r => $"{r.X},{r.Y} {r.Width}x{r.Height}"))})");
        }
        await Player.SmokeAsync(Shot);
        // 灵动背景, which the walk-through leaves on: twice, a second apart, to see it drift.
        Shot("player-dynamic");
        await Task.Delay(1000);
        Shot("player-dynamic-later");
        AppWindow.Resize(new global::Windows.Graphics.SizeInt32(700, 700));
        await Task.Delay(300);
        Player.NextLayout();
        Player.NextLayout();
        await Task.Delay(300);
        // The phone's portrait form: a narrow window, the player with the cover and with lyrics, then the library.
        AppWindow.Resize(new global::Windows.Graphics.SizeInt32(460, 880));
        await Task.Delay(600);
        Player.SmokeLayout(lyrics: false);
        await Task.Delay(700);
        Shot("phone-player-cover");
        {
            // What a click on the close key lands on, in the page's own hit testing.
            var at = Player.CloseKeyCentre();
            var top = Microsoft.UI.Xaml.Media.VisualTreeHelper.FindElementsInHostCoordinates(at, Player).FirstOrDefault();
            CrashLog.Write("smoke", $"close key hit at {at.X:0},{at.Y:0}: {top?.GetType().Name} {(top as FrameworkElement)?.Name} inside close {Player.IsCloseKey(top)}");
        }
        Player.NextLayout();
        await Task.Delay(140);
        Shot("phone-switch-mid");
        await Task.Delay(700);
        Shot("phone-switch-end");
        Player.NextLayout();
        Player.NextLayout();
        await Task.Delay(140);
        Shot("phone-switch-back-mid");
        await Task.Delay(700);
        Player.SmokeLayout(lyrics: true);
        await Task.Delay(1200);
        Shot("phone-player-lyrics");
        Player.SmokeLayout(lyrics: false);
        ClosePlayer();
        await Task.Delay(150);
        Shot("phone-player-closing");
        await Task.Delay(800);
        Shot("phone-home");
        _pointer = null;
        Open(ChartsPage.Songs());
        await Task.Delay(120);
        Shot("phone-push-mid");
        await Task.Delay(1500);
        Back();
        await Task.Delay(120);
        Shot("phone-pop-mid");
        await Task.Delay(800);
        AppWindow.Resize(new global::Windows.Graphics.SizeInt32(1180, 760));
        await Task.Delay(500);
        if (IslandWindow.Instance is { } island) await island.SmokeAsync();
        SelectTab(0);
        CrashLog.Write("smoke", "walk-through finished");
    }
}
