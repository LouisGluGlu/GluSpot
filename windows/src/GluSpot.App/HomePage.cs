using System.Numerics;
using GluSpot.Core.Colors;
using GluSpot.Core.Library;
using GluSpot.Core.Net;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;
using global::Windows.Foundation;
using global::Windows.UI;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace GluSpot.App;

/// <summary>The home page's blocks as saved (the Mac's <c>model.sections</c>): every page edit goes through here.</summary>
public static class HomeStore
{
    private const string Key = "home.sections";
    private static List<HomeSection>? _all;

    /// <summary>Raised when the blocks change somewhere else (a playlist pinned on 歌单).</summary>
    public static event Action? Changed;

    private static string? User => App.Account?.UserId;

    public static List<HomeSection> All
    {
        get
        {
            if (_all is null)
            {
                _all = HomeSections.Load(App.Settings.GetString(Key)) ?? HomeSections.Defaults(User);
                Adopt();
            }
            return _all;
        }
    }

    public static List<HomeSection> Live => HomeSections.Live(All, User);

    /// <summary>A signed-in account's own blocks join the page once.</summary>
    public static void Adopt()
    {
        if (_all is null || User is null) return;
        var key = "home.adopted." + HomeSections.Key(User);
        if (App.Settings.GetBool(key, false) && _all.Count > 0) return;
        _all = HomeSections.Adopt(_all, User);
        App.Settings.SetBool(key, true);
        Save(_all, notify: false);
    }

    public static void Save(List<HomeSection> sections, bool notify = false)
    {
        _all = sections;
        App.Settings.SetString(Key, HomeSections.Save(sections));
        try { App.Settings.Save(); }
        catch (IOException e) { CrashLog.Write("home-save", e); }
        if (notify) Changed?.Invoke();
    }

    public static void Change(string id, Func<HomeSection, HomeSection> edit) =>
        Save(All.Select(s => s.Id == id ? edit(s) : s).ToList());

    public static bool Pinned(string playlist) => All.Any(s => s.Kind == HomeKind.Playlist && s.Ref == playlist);

    public static void TogglePin(Playlist p)
    {
        if (User is not { } u) return;
        Save(Pinned(p.Id)
            ? All.Where(s => !(s.Kind == HomeKind.Playlist && s.Ref == p.Id)).ToList()
            : [.. All, HomeSections.Pin(u, p.Id, p.Title, p.ArtworkUrl)], notify: true);
    }
}

/// <summary>推荐 (the Mac's HomePage): the greeting, the account, then the blocks packed on square columns like
/// Control Center. 编辑首页 (or holding a block) lets them be carried, resized from the corner, removed and added.</summary>
public sealed partial class HomePage : Grid
{
    private const double Gap = 12;
    private const string CellKey = "home.cell";
    private static readonly Spring Reflow = Spring.Compose(0.82, 420);
    private static readonly Spring Lift = Spring.Compose(0.6, 420);
    private static readonly Spring Land = Spring.Compose(0.72, 380);
    private static readonly Spring Enter = Spring.Compose(0.7, 300);

    private sealed class Block
    {
        public required HomeSection Section { get; set; }
        public required Grid Host { get; init; }
        public required Grid Face { get; init; }
        public required Grid Chrome { get; init; }
        public FrameworkElement? Content { get; set; }
        public Vector3 At { get; set; } = new(float.NaN, 0, 0);
        public Size Size { get; set; }
        public bool Placed => !float.IsNaN(At.X);
        /// <summary>What the editing controls were last made for, so they are not made again under a pressed pointer.</summary>
        public string Dressed { get; set; } = "";
    }

    private readonly ScrollViewer _scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
    private readonly StackPanel _column = new() { Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center, Background = new SolidColorBrush(Colors.Transparent) };
    private readonly Grid _head = new() { Height = 44, Padding = new Thickness(4, 0, 4, 0) };
    private readonly StackPanel _account = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    private readonly Grid _signIn = new();
    private readonly Canvas _grid = new() { Background = new SolidColorBrush(Colors.Transparent) };
    private readonly StackPanel _add = new() { Spacing = 0 };
    private readonly Border _tray;
    private readonly Border _editKey;
    private readonly Border _doneKey;
    private readonly Dictionary<string, Block> _blocks = [];
    private FeatureCard? _daily, _fm, _songChart, _artistChart;
    private IReadOnlyList<Playlist> _recommended = [];
    private IReadOnlyList<Playlist> _playlists = [];
    private IReadOnlyList<string> _dailyArts = [];
    private IReadOnlyList<Song> _roam = [];
    private bool _shuffling, _editing;
    private double _width;

    // Carrying a block.
    private string? _drag;
    private Point _grab, _pointer;
    private Point? _movedAt;
    private bool _lifted;
    // Pulling a corner.
    private string? _resizing;
    private (int W, int H) _from;
    private Point _pullStart;
    private Vector2 _pulled;
    private int? _pin;

    public HomePage()
    {
        _column.Padding = new Thickness(0, ListScaffold.TopInset + 8, 0, 12);
        _head.Children.Add(Ui.Text(Greeting(), 32, FontWeights.Bold));
        _editKey = Ui.GlassButton("grid-outline", "编辑首页", () => SetEditing(true), 36, "排列、缩放、添加或移除卡片（也可以长按卡片）");
        _editKey.HorizontalAlignment = HorizontalAlignment.Right;
        _editKey.VerticalAlignment = VerticalAlignment.Center;
        _head.Children.Add(_editKey);
        _doneKey = Ui.GlassButton("checkmark", "完成", () => SetEditing(false), 36);
        _doneKey.HorizontalAlignment = HorizontalAlignment.Right;
        _doneKey.VerticalAlignment = VerticalAlignment.Center;
        _doneKey.Visibility = Visibility.Collapsed;
        _head.Children.Add(_doneKey);
        _column.Children.Add(_head);
        _account.Margin = new Thickness(4, 0, 4, 0);
        _column.Children.Add(_account);
        _column.Children.Add(_signIn);
        _column.Children.Add(_grid);
        _column.Children.Add(_add);
        _scroll.Content = _column;
        // A mouse wheel turned over an empty part scrolls the page and holds it for 3 s (Wheel.HoldPage); a row of covers
        // takes the wheel itself, so this counts only a wheel turned outside one.
        _scroll.AddHandler(PointerWheelChangedEvent, new PointerEventHandler((_, e) =>
        {
            var p = e.GetCurrentPoint(_scroll);
            if (Wheel.Precise(p) || p.Properties.IsHorizontalMouseWheel) return;
            var over = e.OriginalSource as DependencyObject;
            if (over is not CoverStack && (over is null || Ui.Ancestor<CoverStack>(over) is null)) Wheel.HoldPage();
        }), true);
        Children.Add(_scroll);
        _tray = Tray();
        Children.Add(_tray);
        SizeChanged += (_, e) =>
        {
            var w = Math.Max(120, Math.Min(e.NewSize.Width - 48, 1180));
            if (Math.Abs(w - _width) < 1) return;
            _width = w;
            Build();
        };
        Loaded += (_, _) =>
        {
            App.History.Changed += OnHistory;
            HomeStore.Changed += OnStore;
            Build();
        };
        Unloaded += (_, _) =>
        {
            App.History.Changed -= OnHistory;
            HomeStore.Changed -= OnStore;
            if (_editing) SetEditing(false);
        };
        // A click on the page around the blocks finishes editing; so does Esc.
        Tapped += (_, e) =>
        {
            if (_editing && (ReferenceEquals(e.OriginalSource, _grid) || ReferenceEquals(e.OriginalSource, _column) || ReferenceEquals(e.OriginalSource, _scroll) || ReferenceEquals(e.OriginalSource, this))) SetEditing(false);
        };
        KeyDown += (_, e) =>
        {
            if (_editing && e.Key == global::Windows.System.VirtualKey.Escape) { SetEditing(false); e.Handled = true; }
        };
    }

    private void OnHistory(object? sender, EventArgs e) => DispatcherQueue.TryEnqueue(() => Refill(HomeKind.Recent, HomeKind.Again));

    private void OnStore() => DispatcherQueue.TryEnqueue(() => { Render(); Lay(true); });

    private static string Greeting() => DateTime.Now.Hour switch
    {
        >= 5 and <= 10 => "早上好",
        >= 11 and <= 13 => "中午好",
        >= 14 and <= 17 => "下午好",
        _ => "晚上好",
    };

    /// <summary>The cells keep a card's size and the window takes as many columns as fit (at least the phone's four).</summary>
    private static double CellTarget => App.Settings.GetDouble(CellKey) ?? 130;
    private int Cols => Math.Max(4, (int)((_width + Gap) / (CellTarget + Gap)));
    private double CellSize => (_width - Gap * (Cols - 1)) / Cols;
    private double Span(int n) => n * CellSize + Math.Max(0, n - 1) * Gap;

    /// <summary>Called when the account changes and after loading: everything that depends on it.</summary>
    public async void Reload()
    {
        HomeStore.Adopt();
        Build();
        if (App.Account is not { } a) return;
        try
        {
            _recommended = await App.Netease.RecommendedPlaylistsAsync();
            Refill(HomeKind.Recommended);
        }
        catch (NcmException) { }
        try
        {
            var daily = await App.Netease.DailySongsAsync();
            _dailyArts = daily.Select(s => s.ArtworkUrl).Where(x => x.Length > 0).Take(5).ToList();
            _daily?.SetArts(_dailyArts);
        }
        catch (NcmException) { }
        try
        {
            _roam = await Roaming.BatchAsync();
            _fm?.SetArts(_roam.Select(s => s.ArtworkUrl).Where(x => x.Length > 0).Take(5).ToList());
        }
        catch (NcmException) { }
        try
        {
            _playlists = await App.Netease.PlaylistsAsync(a.UserId);
            if (_editing) FillAdd();
        }
        catch (NcmException) { }
    }

    /// <summary>The chart cards show the chart's first covers and its top three (HomePage.swift .songChart).</summary>
    private static async Task FillSongChart(FeatureCard card)
    {
        var top = await ChartsPage.TopSongsAsync();
        if (top.Count == 0) return;
        card.SetSubtitle(string.Join(" · ", top.Take(3).Select(x => x.Song.Title)));
        card.SetArts(top.Take(6).Select(x => x.Song.ArtworkUrl).Where(x => x.Length > 0).Take(5).ToList());
    }

    private static async Task FillArtistChart(FeatureCard card)
    {
        var top = await ChartsPage.TopArtistsAsync();
        if (top.Count == 0) return;
        card.SetSubtitle(string.Join(" · ", top.Take(3).Select(x => x.Name)));
        card.SetArts(top.Take(6).Select(x => x.Avatar).Where(x => x.Length > 0).Take(5).ToList());
    }

    private void Build()
    {
        if (_width <= 0) return;
        _column.Width = _width;
        _account.Children.Clear();
        _signIn.Children.Clear();
        if (App.Account is { } a)
        {
            _account.Children.Add(new CoverView(a.AvatarUrl, 12, 100) { Width = 24, Height = 24 });
            _account.Children.Add(Ui.Text($"网易云 · {a.Nickname}", 13, null, Ink.Secondary));
        }
        else
        {
            var b = Ui.Bordered("person", "登录网易云音乐", () => App.Window?.Login(), true);
            b.Padding = new Thickness(20, 10, 20, 10);
            b.Margin = new Thickness(0, 4, 0, 4);
            _signIn.Children.Add(b);
        }
        // The cells changed size: list blocks lay their covers out again.
        foreach (var b in _blocks.Values.Where(b => b.Section.List)) Fill(b);
        Render();
        Lay(false);
    }

    // MARK: blocks

    /// <summary>Makes the page's blocks match the saved ones: new ones come in, removed ones go.</summary>
    private void Render()
    {
        var live = HomeStore.Live;
        var ids = live.Select(s => s.Id).ToHashSet();
        foreach (var gone in _blocks.Keys.Where(k => !ids.Contains(k)).ToList())
        {
            var host = _blocks[gone].Host;
            _blocks.Remove(gone);
            host.IsHitTestVisible = false;
            host.CenterPoint = new Vector3((float)host.Width / 2, (float)host.Height / 2, 0);
            Motion.To(host, "Scale", new Vector3(0.5f, 0.5f, 1), Reflow);
            Motion.FadeOut(host, 180);
            Later(220, () => _grid.Children.Remove(host));
        }
        foreach (var s in live)
        {
            if (_blocks.TryGetValue(s.Id, out var b))
            {
                var relay = b.Section.Layout != s.Layout;
                b.Section = s;
                if (relay) Fill(b);
            }
            else
            {
                b = Make(s);
                _blocks[s.Id] = b;
                _grid.Children.Add(b.Host);
            }
            Dress(b);
        }
        if (_editing) FillAdd();
    }

    private Block Make(HomeSection s)
    {
        var face = new Grid();
        var chrome = new Grid { Visibility = Visibility.Collapsed };
        var host = new Grid();
        host.Children.Add(face);
        host.Children.Add(chrome);
        var b = new Block { Section = s, Host = host, Face = face, Chrome = chrome };
        Fill(b);
        Hold(b);
        return b;
    }

    /// <summary>The block's content for its kind (and, for rows of covers, the page's width and whether editing).</summary>
    private void Fill(Block b)
    {
        b.Face.Children.Clear();
        var s = b.Section;
        FrameworkElement c = s.Kind switch
        {
            HomeKind.Daily => _daily = new FeatureCard("每日推荐", "根据你的口味，每天 6:00 更新", (new Rgb(1, 0.36, 0.478), new Rgb(0.69, 0.188, 0.43)), "网",
                () => Tap(() => App.Window?.Open(ListPages.Daily()))),
            HomeKind.Fm => _fm = new FeatureCard("网易云漫游", $"风格：{Roaming.Mode.Label}{(Roaming.DjOn && Roaming.Mode.Id == "DEFAULT" ? " · 私人 DJ" : "")}", (new Rgb(0.227, 0.482, 0.835), new Rgb(0.106, 0.165, 0.42)), "网", () => Tap(PlayRoam)),
            HomeKind.QqRoam => new FeatureCard("QQ 音乐漫游", "风格：猜你喜欢", (new Rgb(0.192, 0.761, 0.486), new Rgb(0.075, 0.42, 0.271)), "Q", () => { }),
            HomeKind.SongChart => _songChart = new FeatureCard("歌曲排行榜", "网易云 · QQ 音乐 · 酷狗 综合排名", (Rgb.FromHex(0xFF7A45), Rgb.FromHex(0xC2185B)), "G", () => App.Window?.Open(ChartsPage.Songs())),
            HomeKind.ArtistChart => _artistChart = new FeatureCard("歌手排行榜", "网易云 · QQ 音乐 · 酷狗 综合排名", (Rgb.FromHex(0x7B4BFF), Rgb.FromHex(0x2B1F7A)), "G", () => App.Window?.Open(ChartsPage.Artists())),
            HomeKind.Playlist => new PinnedCard(s, () => Tap(() => App.Window?.Open(ListPages.Playlist(_playlists.FirstOrDefault(p => p.Id == s.Ref) ?? new Playlist(s.Ref, s.Title, s.Art, 0, false))))),
            HomeKind.Recommended => Shelf(s, "推荐歌单", _recommended.Select(p => new StackItem(p.ArtworkUrl, p.Title, $"{p.TrackCount} 首", () => Tap(() => App.Window?.Open(ListPages.Playlist(p))))).ToList(),
                _recommended.Count == 0 && App.Account is not null),
            _ => Songs(s),
        };
        if (s.Kind == HomeKind.Daily && _dailyArts.Count > 0) _daily!.SetArts(_dailyArts);
        if (s.Kind == HomeKind.Fm && _roam.Count > 0) _fm!.SetArts(_roam.Select(x => x.ArtworkUrl).Where(x => x.Length > 0).Take(5).ToList());
        if (s.Kind == HomeKind.SongChart) _ = FillSongChart(_songChart!);
        if (s.Kind == HomeKind.ArtistChart) _ = FillArtistChart(_artistChart!);
        b.Content = c;
        b.Face.Children.Add(c);
        c.IsHitTestVisible = !_editing;
    }

    /// <summary>Lays the rows of covers of these kinds out again, with what has newly arrived.</summary>
    private void Refill(params HomeKind[] kinds)
    {
        foreach (var b in _blocks.Values.Where(b => kinds.Contains(b.Section.Kind))) Fill(b);
        Lay(true);
    }

    private FrameworkElement Songs(HomeSection s)
    {
        var songs = s.Kind == HomeKind.Recent ? App.History.Entries.Take(20).Select(e => e.Song).ToList() : App.History.Again.ToList();
        return Shelf(s, s.Name, songs.Select((x, i) => new StackItem(x.ArtworkUrl, x.Title, x.Artist, () => Tap(() => _ = App.Playback.PlayAsync(songs, i)))).ToList(), false,
            "播放过的歌曲将显示在这里");
    }

    /// <summary>A titled row of covers: stacked sideways, or opening downwards on the page's columns; while editing just
    /// the first row.</summary>
    private FrameworkElement Shelf(HomeSection s, string name, IReadOnlyList<StackItem> items, bool loading, string? empty = null)
    {
        var panel = new StackPanel { Spacing = 4, Padding = new Thickness(0, 12, 0, 0), Background = new SolidColorBrush(Colors.Transparent) };
        var title = new Grid();
        var head = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        head.Children.Add(Ui.Text(name, 20, FontWeights.Bold));
        head.Children.Add(Ui.Tag(s.Account == "local" ? "local" : "netease:"));
        title.Children.Add(head);
        if (s.Kind == HomeKind.Recommended && !_editing)
        {
            var more = new TextLink("换一批", Ink.Accent, () => _ = Shuffle()) { HorizontalAlignment = HorizontalAlignment.Right };
            title.Children.Add(more);
        }
        panel.Children.Add(title);
        if (items.Count == 0)
        {
            if (loading) panel.Children.Add(new CatLoader { Width = 72, Height = 72, Margin = new Thickness(0, 24, 0, 24) });
            else if (empty is not null)
            {
                var t = Ui.Text(empty, 13, null, Ink.Secondary);
                t.Margin = new Thickness(0, 8, 0, 8);
                panel.Children.Add(t);
            }
            return panel;
        }
        if (_editing || s.Layout == "grid")
        {
            var shown = _editing ? items.Take(Cols).ToList() : items;
            var cell = CellSize;
            var g = new Grid { ColumnSpacing = Gap, RowSpacing = 14 };
            for (var c = 0; c < Cols; c++) g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(cell) });
            for (var i = 0; i < shown.Count; i++)
            {
                if (i % Cols == 0) g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                var item = shown[i];
                var tile = new StackPanel { Spacing = 4, Background = new SolidColorBrush(Colors.Transparent) };
                tile.Children.Add(new CoverView(item.Art, 14, 400) { Width = cell, Height = cell });
                var t = Ui.Text(item.Title, 14, null, null, 2);
                t.Height = 38;
                tile.Children.Add(t);
                tile.Children.Add(Ui.Text(item.Sub, 12, null, Ink.Secondary));
                Ui.Pressable(tile, item.Open);
                Grid.SetRow(tile, i / Cols);
                Grid.SetColumn(tile, i % Cols);
                g.Children.Add(tile);
            }
            panel.Children.Add(g);
        }
        else
        {
            var size = Math.Max(112, Math.Min(210, CellSize * 1.55));
            panel.Children.Add(new CoverStack(items, size, s.Id) { Width = _width + 32, Margin = new Thickness(-16, 0, -16, 0) });
        }
        return panel;
    }

    /// <summary>Lets go of a block that was held is not a tap on it.</summary>
    private void Tap(Action run)
    {
        if (!_editing) run();
    }

    // MARK: layout

    /// <summary>Packs the blocks and moves each to its place; with <paramref name="animate"/> they slide there.</summary>
    private void Lay(bool animate)
    {
        if (_width <= 0) return;
        var live = HomeStore.Live.Where(s => _blocks.ContainsKey(s.Id)).ToList();
        var cols = Cols;
        var items = new List<BlockPacking.Item>();
        var sizes = new List<Size>();
        foreach (var s in live)
        {
            var b = _blocks[s.Id];
            var w = s.List ? cols : Math.Min(cols, Math.Max(1, s.W));
            var wide = Span(w);
            double tall;
            if (s.List)
            {
                // Grows down to its content: measured free of the height it was given last time (an element with a
                // set height measures as that height, so a shelf sized while loading kept one clipped row of covers).
                b.Face.Width = wide;
                b.Face.Height = double.NaN;
                if (b.Content is { } content) content.Height = double.NaN;
                b.Face.Measure(new Size(wide, double.PositiveInfinity));
                tall = Math.Ceiling(b.Face.DesiredSize.Height);
                b.Face.Height = tall;
                b.Size = default;
            }
            else tall = Span(s.H);
            items.Add(new BlockPacking.Item(w, tall, _resizing == s.Id ? _pin : null));
            sizes.Add(_resizing == s.Id ? Pulled(s) : new Size(wide, tall));
        }
        var (spots, height) = BlockPacking.Place(items, cols, Gap);
        for (var i = 0; i < live.Count; i++)
        {
            var b = _blocks[live[i].Id];
            var to = new Vector3((float)(spots[i].Col * (CellSize + Gap)), (float)spots[i].Top, 0);
            var size = sizes[i];
            var fresh = !b.Placed;
            if (b.Size != size)
            {
                b.Size = size;
                b.Host.Width = b.Face.Width = size.Width;
                b.Host.Height = b.Face.Height = size.Height;
                if (b.Content is { } c) { c.Width = size.Width; c.Height = live[i].List ? double.NaN : size.Height; }
            }
            if (b.At == to && !fresh) continue;
            b.At = to;
            // The carried block follows the pointer; it lands on its place when let go.
            if (_drag == b.Section.Id) continue;
            if (fresh || !animate)
            {
                b.Host.Translation = to;
                if (fresh && animate)
                {
                    b.Host.CenterPoint = new Vector3((float)size.Width / 2, (float)size.Height / 2, 0);
                    b.Host.Scale = new Vector3(0.5f, 0.5f, 1);
                    Motion.To(b.Host, "Scale", Vector3.One, Reflow);
                    Motion.FadeIn(b.Host, 200);
                }
            }
            else Motion.To(b.Host, "Translation", to, Reflow);
        }
        _grid.Height = height;
    }

    /// <summary>The size a pulled corner shows: following the pointer, within one cell and the whole grid.</summary>
    private Size Pulled(HomeSection s) => new(
        Math.Min(Span(Cols) * 1.06, Math.Max(Span(1) * 0.85, Span(Math.Min(Cols, _from.W)) + _pulled.X)),
        Math.Min(Span(BlockPacking.Tallest) * 1.06, Math.Max(Span(1) * 0.85, Span(_from.H) + _pulled.Y)));

    private void Later(int ms, Action run)
    {
        var t = DispatcherQueue.CreateTimer();
        t.Interval = TimeSpan.FromMilliseconds(ms);
        t.IsRepeating = false;
        t.Tick += (_, _) => run();
        t.Start();
    }

    // MARK: editing

    private void SetEditing(bool on)
    {
        if (on == _editing) return;
        _editing = on;
        if (!on) { _drag = null; _resizing = null; }
        Swap(_editKey, !on);
        Swap(_doneKey, on);
        foreach (var b in _blocks.Values)
        {
            if (b.Section.List) Fill(b);
            else if (b.Content is { } c) c.IsHitTestVisible = !on;
            Dress(b);
        }
        Lay(true);
        if (on)
        {
            FillAdd();
            _tray.Visibility = Visibility.Visible;
            Motion.Arrive(_tray, 0, 60, Enter, 200);
            _column.Padding = new Thickness(0, ListScaffold.TopInset + 8, 0, 140);
            Focus(FocusState.Programmatic);
        }
        else
        {
            _add.Children.Clear();
            Motion.To(_tray, "Translation", new Vector3(0, 60, 0), Enter);
            Motion.FadeOut(_tray, 160);
            Later(200, () => { if (!_editing) _tray.Visibility = Visibility.Collapsed; });
            _column.Padding = new Thickness(0, ListScaffold.TopInset + 8, 0, 12);
        }
    }

    private static void Swap(FrameworkElement e, bool show)
    {
        if (show)
        {
            e.Visibility = Visibility.Visible;
            e.CenterPoint = new Vector3((float)e.ActualWidth / 2, (float)e.ActualHeight / 2, 0);
            e.Scale = new Vector3(0.8f, 0.8f, 1);
            Motion.To(e, "Scale", Vector3.One, Motion.Snappy);
            Motion.FadeIn(e, 160);
        }
        else e.Visibility = Visibility.Collapsed;
    }

    /// <summary>A block while editing: a little smaller, a minus to remove it, the corner to pull, and for rows of covers
    /// the switch between sideways and downwards.</summary>
    private void Dress(Block b)
    {
        Pose(b);
        b.Chrome.Visibility = _editing ? Visibility.Visible : Visibility.Collapsed;
        var key = _editing ? "on:" + b.Section.Layout : "off";
        if (key == b.Dressed) return;
        b.Dressed = key;
        b.Chrome.Children.Clear();
        if (!_editing) return;
        var id = b.Section.Id;
        // Over the content, so a press carries the block instead of opening it.
        var catcher = new Grid { Background = new SolidColorBrush(Colors.Transparent) };
        catcher.PointerPressed += (_, e) => StartDrag(b, e);
        catcher.PointerMoved += (_, e) => MoveDrag(e);
        catcher.PointerReleased += (_, e) => { catcher.ReleasePointerCapture(e.Pointer); LandCarried(); };
        catcher.PointerCaptureLost += (_, _) => LandCarried();
        b.Chrome.Children.Add(catcher);

        var minus = new Border
        {
            Width = 26, Height = 26, CornerRadius = new CornerRadius(13), Background = new SolidColorBrush(Color.FromArgb(240, 235, 235, 235)),
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(-6, -6, 0, 0),
            Child = new Rectangle { Width = 11, Height = 2.2, RadiusX = 1.1, RadiusY = 1.1, Fill = new SolidColorBrush(Colors.Black) },
        };
        ToolTipService.SetToolTip(minus, "移除");
        Ui.Pressable(minus, () => HomeStore.Save(HomeStore.All.Where(s => s.Id != id).ToList(), notify: true));
        b.Chrome.Children.Add(minus);
        Pop(minus);

        if (b.Section.List)
        {
            var grid = b.Section.Layout == "grid";
            var chip = new Border
            {
                CornerRadius = new CornerRadius(12), Padding = new Thickness(10, 5, 10, 5), Margin = new Thickness(8, 14, 8, 8),
                Background = new SolidColorBrush(Color.FromArgb(240, 235, 235, 235)),
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                Child = Ui.Text(grid ? "向下展开" : "横向滑动", 12, null, new SolidColorBrush(Colors.Black)),
            };
            ToolTipService.SetToolTip(chip, grid ? "改为横向滑动" : "改为向下展开");
            Ui.Pressable(chip, () => HomeStore.Save(HomeStore.All.Select(s => s.Id == id ? s with { Layout = grid ? "row" : "grid" } : s).ToList(), notify: true));
            b.Chrome.Children.Add(chip);
            Pop(chip);
        }
        else
        {
            // The curved bar following the block's rounded corner.
            var arc = new Path
            {
                Data = (Geometry)Microsoft.UI.Xaml.Markup.XamlReader.Load(
                    "<Geometry xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation'>M 51.4,36.8 A 20,20 0 0 1 36.8,51.4</Geometry>"),
                Stroke = new SolidColorBrush(Colors.White), StrokeThickness = 5, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
            };
            var handle = new Grid
            {
                Width = 58, Height = 58, Background = new SolidColorBrush(Colors.Transparent),
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, -14, -14),
            };
            handle.Children.Add(arc);
            ToolTipService.SetToolTip(handle, "拖动调整大小");
            handle.PointerPressed += (_, e) => StartPull(b, handle, e);
            handle.PointerMoved += (_, e) => Pull(b, e);
            handle.PointerReleased += (_, e) => { handle.ReleasePointerCapture(e.Pointer); EndPull(b); };
            handle.PointerCaptureLost += (_, _) => EndPull(b);
            b.Chrome.Children.Add(handle);
            Pop(handle);
        }
    }

    /// <summary>A little smaller while editing; full size while its corner is pulled.</summary>
    private void Pose(Block b)
    {
        var scale = _editing && _resizing != b.Section.Id ? 0.965f : 1f;
        b.Face.CenterPoint = new Vector3((float)b.Size.Width / 2, (float)b.Size.Height / 2, 0);
        Motion.To(b.Face, "Scale", new Vector3(scale, scale, 1), Enter);
    }

    private static void Pop(FrameworkElement e)
    {
        e.Loaded += (_, _) =>
        {
            e.CenterPoint = new Vector3((float)e.ActualWidth / 2, (float)e.ActualHeight / 2, 0);
            e.Scale = new Vector3(0.3f, 0.3f, 1);
            Motion.To(e, "Scale", Vector3.One, Motion.Bouncy);
        };
    }

    /// <summary>Holding a block still for a moment starts editing, as on the Mac.</summary>
    private void Hold(Block b)
    {
        Microsoft.UI.Dispatching.DispatcherQueueTimer? timer = null;
        Point at = default;
        b.Host.AddHandler(PointerPressedEvent, new PointerEventHandler((_, e) =>
        {
            if (_editing || !e.GetCurrentPoint(b.Host).Properties.IsLeftButtonPressed) return;
            at = e.GetCurrentPoint(this).Position;
            timer?.Stop();
            timer = DispatcherQueue.CreateTimer();
            timer.Interval = TimeSpan.FromMilliseconds(450);
            timer.IsRepeating = false;
            timer.Tick += (_, _) => SetEditing(true);
            timer.Start();
        }), true);
        b.Host.AddHandler(PointerMovedEvent, new PointerEventHandler((_, e) =>
        {
            if (timer is null) return;
            var p = e.GetCurrentPoint(this).Position;
            if (Math.Abs(p.X - at.X) > 8 || Math.Abs(p.Y - at.Y) > 8) { timer.Stop(); timer = null; }
        }), true);
        void Cancel(object s, PointerRoutedEventArgs e) { timer?.Stop(); timer = null; }
        b.Host.AddHandler(PointerReleasedEvent, new PointerEventHandler(Cancel), true);
        b.Host.AddHandler(PointerCanceledEvent, new PointerEventHandler(Cancel), true);
    }

    private void StartDrag(Block b, PointerRoutedEventArgs e)
    {
        if (_resizing is not null || !e.GetCurrentPoint(b.Host).Properties.IsLeftButtonPressed) return;
        ((UIElement)e.OriginalSource).CapturePointer(e.Pointer);
        _pointer = e.GetCurrentPoint(_grid).Position;
        _grab = new Point(_pointer.X - b.At.X, _pointer.Y - b.At.Y);
        _movedAt = null;
        _drag = b.Section.Id;
        _lifted = false;
        Canvas.SetZIndex(b.Host, 100);
        e.Handled = true;
    }

    private void MoveDrag(PointerRoutedEventArgs e)
    {
        if (_drag is not { } d || !_blocks.TryGetValue(d, out var b)) return;
        _pointer = e.GetCurrentPoint(_grid).Position;
        var to = new Vector3((float)(_pointer.X - _grab.X), (float)(_pointer.Y - _grab.Y), 0);
        if (!_lifted)
        {
            // A click without a move is not a carry.
            if (Vector3.Distance(to, b.At) < 4) return;
            _lifted = true;
            b.Face.CenterPoint = new Vector3((float)b.Size.Width / 2, (float)b.Size.Height / 2, 0);
            Motion.To(b.Face, "Scale", new Vector3(1.03f, 1.03f, 1), Lift);
            b.Host.Opacity = 0.92;
        }
        Motion.To(b.Host, "Translation", to, new Spring(0.08, 1));
        Hover(d);
        EdgeScroll();
    }

    /// <summary>Onto the block under the pointer, once per real move, so blocks of different sizes can't flicker.</summary>
    private void Hover(string d)
    {
        if (_movedAt is { } m && Math.Abs(_pointer.X - m.X) + Math.Abs(_pointer.Y - m.Y) < 28) return;
        var target = _blocks.Values.FirstOrDefault(x => x.Section.Id != d && x.Placed &&
            new Rect(x.At.X, x.At.Y, x.Size.Width, x.Size.Height).Contains(_pointer));
        if (target is null) return;
        _movedAt = _pointer;
        HomeStore.Save(HomeSections.Move(HomeStore.All, d, target.Section.Id));
        Lay(true);
    }

    /// <summary>Near the top or bottom the page scrolls under the carried block.</summary>
    private void EdgeScroll()
    {
        var y = _grid.TransformToVisual(_scroll).TransformPoint(_pointer).Y;
        var speed = y < 90 ? -Math.Min(1, (90 - y) / 90) * 14 : y > _scroll.ActualHeight - 90 ? Math.Min(1, (y - (_scroll.ActualHeight - 90)) / 90) * 14 : 0;
        if (speed != 0) _scroll.ChangeView(null, Math.Max(0, _scroll.VerticalOffset + speed), null, true);
    }

    /// <summary>The carried block springs into its slot.</summary>
    private void LandCarried()
    {
        if (_drag is not { } d) return;
        _drag = null;
        if (!_blocks.TryGetValue(d, out var b)) return;
        Motion.To(b.Host, "Translation", b.At, Land);
        Motion.To(b.Face, "Scale", new Vector3(0.965f, 0.965f, 1), Land);
        b.Host.Opacity = 1;
        Later(400, () => { if (_drag != d) Canvas.SetZIndex(b.Host, 0); });
    }

    private void StartPull(Block b, UIElement handle, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(handle).Properties.IsLeftButtonPressed) return;
        handle.CapturePointer(e.Pointer);
        e.Handled = true;
        var s = b.Section;
        _from = (Math.Min(Cols, s.W), s.H);
        _pullStart = e.GetCurrentPoint(this).Position;
        _pulled = Vector2.Zero;
        _pin = (int)Math.Round(b.At.X / (CellSize + Gap));
        _resizing = s.Id;
        Canvas.SetZIndex(b.Host, 50);
        Pose(b);
    }

    private void Pull(Block b, PointerRoutedEventArgs e)
    {
        if (_resizing != b.Section.Id) return;
        var p = e.GetCurrentPoint(this).Position;
        _pulled = new Vector2((float)(p.X - _pullStart.X), (float)(p.Y - _pullStart.Y));
        var now = (W: Math.Min(Cols, b.Section.W), b.Section.H);
        var step = CellSize + Gap;
        var w = BlockPacking.Next(now.W, _from.W + _pulled.X / step);
        var h = BlockPacking.Next(now.H, _from.H + _pulled.Y / step);
        var to = BlockPacking.Nearest(w, h, Cols, now);
        if (to != now) HomeStore.Change(b.Section.Id, s => s with { W = to.W, H = to.H });
        b.Section = HomeStore.All.First(s => s.Id == b.Section.Id);
        Lay(true);
    }

    /// <summary>The edge springs onto the size it committed to.</summary>
    private void EndPull(Block b)
    {
        if (_resizing != b.Section.Id) return;
        var from = b.Size;
        _resizing = null;
        _pin = null;
        Lay(true);
        var to = b.Size;
        b.Size = from;
        Grow(b, from, to);
        Pose(b);
        Later(400, () => Canvas.SetZIndex(b.Host, 0));
    }

    /// <summary>Width and height eased from what was pulled to the committed size.</summary>
    private void Grow(Block b, Size from, Size to)
    {
        var start = DateTime.Now;
        void Step(object? sender, object e)
        {
            var t = Math.Min(1, (DateTime.Now - start).TotalMilliseconds / 320);
            var k = 1 - Math.Pow(1 - t, 3);
            var size = new Size(from.Width + (to.Width - from.Width) * k, from.Height + (to.Height - from.Height) * k);
            b.Host.Width = b.Face.Width = size.Width;
            b.Host.Height = b.Face.Height = size.Height;
            if (b.Content is { } c) { c.Width = size.Width; c.Height = size.Height; }
            if (t >= 1)
            {
                b.Size = to;
                CompositionTarget.Rendering -= Step;
            }
        }
        CompositionTarget.Rendering += Step;
    }

    /// <summary>添加卡片: what is not on the page yet.</summary>
    private void FillAdd()
    {
        _add.Children.Clear();
        var add = HomeSections.Addable(HomeStore.All, App.Account?.UserId, _playlists.Select(p => (p.Id, p.Title, p.ArtworkUrl)), charts: true);
        if (add.Count == 0) return;
        var title = Ui.Text("添加卡片", 20, FontWeights.Bold);
        title.Margin = new Thickness(4, 24, 0, 6);
        _add.Children.Add(title);
        foreach (var s in add)
        {
            var row = new Grid { Padding = new Thickness(8, 10, 8, 10), CornerRadius = new CornerRadius(10), Background = new SolidColorBrush(Colors.Transparent) };
            var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
            line.Children.Add(Icons.Make("add", 17, Ink.Accent));
            line.Children.Add(Ui.Tag(s.Account == "local" ? "local" : "netease:"));
            line.Children.Add(Ui.Text(s.Name, 14));
            row.Children.Add(line);
            Ui.Hover(row, 6);
            Ui.Pressable(row, () => HomeStore.Save([.. HomeStore.All, s], notify: true));
            _add.Children.Add(row);
        }
    }

    /// <summary>The tray under the page while editing: the cards' size.</summary>
    private Border Tray()
    {
        var panel = new StackPanel { Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center };
        var label = Ui.Text("卡片大小", 12, null, Ink.Secondary);
        label.HorizontalAlignment = HorizontalAlignment.Center;
        panel.Children.Add(label);
        var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, Padding = new Thickness(2), CornerRadius = new CornerRadius(9), Background = Ink.Fill(8) };
        var choices = new[] { ("小", 110.0), ("中", 130.0), ("大", 160.0) };
        var cells = new List<Border>();
        void Mark()
        {
            for (var i = 0; i < cells.Count; i++) cells[i].Background = Math.Abs(CellTarget - choices[i].Item2) < 1 ? Ink.Fill(22) : new SolidColorBrush(Colors.Transparent);
        }
        foreach (var (name, cell) in choices)
        {
            var key = new Border { Width = 84, Height = 28, CornerRadius = new CornerRadius(7), Child = new TextBlock { Text = name, FontSize = 13, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
            key.BackgroundTransition = new BrushTransition { Duration = TimeSpan.FromMilliseconds(150) };
            Ui.Pressable(key, () =>
            {
                App.Settings.SetDouble(CellKey, cell);
                try { App.Settings.Save(); }
                catch (IOException ex) { CrashLog.Write("home-cell", ex); }
                Mark();
                foreach (var b in _blocks.Values.Where(b => b.Section.List)) Fill(b);
                Lay(true);
            });
            cells.Add(key);
            keys.Children.Add(key);
        }
        Mark();
        panel.Children.Add(keys);
        var tray = Glass.Make(panel, 28);
        tray.Padding = new Thickness(16);
        tray.Margin = new Thickness(16, 0, 16, 12);
        tray.HorizontalAlignment = HorizontalAlignment.Center;
        tray.VerticalAlignment = VerticalAlignment.Bottom;
        tray.Visibility = Visibility.Collapsed;
        return tray;
    }

    // MARK: actions

    private async void PlayRoam()
    {
        try
        {
            var songs = _roam;
            _roam = [];
            await Roaming.PlayAsync(songs);
            _roam = await Roaming.BatchAsync();
            _fm?.SetArts(_roam.Select(s => s.ArtworkUrl).Where(x => x.Length > 0).Take(5).ToList());
        }
        catch (NcmException e) { App.Window?.ShowError(e.Message); }
    }

    /// <summary>换一批: other picks for you and what is hot, leaving out what is shown.</summary>
    private async Task Shuffle()
    {
        if (_shuffling) return;
        _shuffling = true;
        try
        {
            var seen = _recommended.Select(p => p.Id).ToHashSet();
            var picks = await App.Netease.PersonalizedPlaylistsAsync();
            var hot = await App.Netease.HotPlaylistsAsync(Random.Shared.Next(15) * 30);
            var pool = picks.Concat(hot.OrderBy(_ => Random.Shared.Next())).Where(p => seen.Add(p.Id)).Take(30).ToList();
            if (pool.Count > 0) { _recommended = pool; Refill(HomeKind.Recommended); }
        }
        catch (NcmException e) { App.Window?.ShowError(e.Message); }
        finally { _shuffling = false; }
    }

    /// <summary>Smoke: editing shown, then left.</summary>
    public void SmokeEdit(bool on) => SetEditing(on);
}

/// <summary>A playlist pinned to the home page (the Mac's PinnedCard): its shape picks the layout — the cover beside the
/// name when long, above it when tall, and the cover filling the block otherwise.</summary>
public sealed partial class PinnedCard : Grid
{
    private readonly HomeSection _s;

    public PinnedCard(HomeSection s, Action open)
    {
        _s = s;
        CornerRadius = new CornerRadius(24);
        Background = Ink.Fill(7);
        SizeChanged += (_, e) =>
        {
            if (Math.Abs(e.NewSize.Width - e.PreviousSize.Width) > 0.5 || Math.Abs(e.NewSize.Height - e.PreviousSize.Height) > 0.5) Lay(e.NewSize);
        };
        Ui.Pressable(this, open);
        Ui.Springy(this, 0.96f);
    }

    private string Shape(Size s) => s.Height < 118 && s.Width >= 150 ? "strip" : s.Width > s.Height * 1.6 ? "wide" : s.Height > s.Width * 1.35 && s.Width >= 118 ? "tall" : "fill";

    private string _shape = "";

    private void Lay(Size size)
    {
        var shape = Shape(size);
        if (shape == _shape) return;
        _shape = shape;
        Children.Clear();
        var white = new SolidColorBrush(Colors.White);
        if (shape == "fill")
        {
            var small = size.Width < 118;
            Children.Add(new CoverView(_s.Art, 0, 600));
            Children.Add(new Rectangle
            {
                Fill = new LinearGradientBrush
                {
                    StartPoint = new Point(0, 0), EndPoint = new Point(0, 1),
                    GradientStops = { new GradientStop { Offset = 0.5, Color = Color.FromArgb(0, 0, 0, 0) }, new GradientStop { Offset = 1, Color = Color.FromArgb(153, 0, 0, 0) } },
                },
            });
            var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(small ? 8 : 16) };
            words.Children.Add(Ui.Text(_s.Title, small ? 12 : 18, FontWeights.Bold, white, 2));
            if (!small) words.Children.Add(Ui.Text("置顶歌单", 12, null, new SolidColorBrush(Color.FromArgb(191, 255, 255, 255))));
            Children.Add(words);
            return;
        }
        if (shape == "strip")
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Padding = new Thickness(12), VerticalAlignment = VerticalAlignment.Center };
            var side = Math.Max(20, size.Height - 24);
            row.Children.Add(new CoverView(_s.Art, 12, 300) { Width = side, Height = side });
            var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center, MaxWidth = Math.Max(20, size.Width - side - 48) };
            words.Children.Add(Ui.Text(_s.Title, 15, FontWeights.SemiBold, null, 2));
            words.Children.Add(Ui.Text("置顶歌单", 12, null, Ink.Secondary));
            row.Children.Add(words);
            Children.Add(row);
            return;
        }
        // The cover washed out behind, so a block of any shape reads as this playlist.
        var wash = new CoverView(_s.Art, 0, 200) { Opacity = 0.9 };
        wash.RenderTransformOrigin = new Point(0.5, 0.5);
        wash.RenderTransform = new ScaleTransform { ScaleX = 1.3, ScaleY = 1.3 };
        Children.Add(wash);
        Children.Add(new Border { Background = new SolidColorBrush(Color.FromArgb(150, 0, 0, 0)) });
        if (shape == "wide")
        {
            var side = Math.Max(20, size.Height - 28);
            var row = new Grid { Padding = new Thickness(14), ColumnSpacing = 16 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition());
            var cover = new CoverView(_s.Art, 16, 400) { Width = side, Height = side };
            cover.WithShadow(16, 0.3f, 4);
            row.Children.Add(cover);
            var words = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
            words.Children.Add(Ui.Text(_s.Title, size.Height > 220 ? 26 : 19, FontWeights.Bold, white, 3));
            words.Children.Add(Ui.Text("置顶歌单", 13, null, new SolidColorBrush(Color.FromArgb(191, 255, 255, 255))));
            Grid.SetColumn(words, 1);
            row.Children.Add(words);
            Children.Add(row);
        }
        else
        {
            var col = new Grid { Padding = new Thickness(14), RowSpacing = 4 };
            col.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            col.RowDefinitions.Add(new RowDefinition());
            col.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            col.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var side = size.Width - 28;
            var cover = new CoverView(_s.Art, 16, 400) { Width = side, Height = side };
            cover.WithShadow(16, 0.3f, 4);
            col.Children.Add(cover);
            var t = Ui.Text(_s.Title, 18, FontWeights.Bold, white, 3);
            Grid.SetRow(t, 2);
            col.Children.Add(t);
            var sub = Ui.Text("置顶歌单", 12, null, new SolidColorBrush(Color.FromArgb(191, 255, 255, 255)));
            Grid.SetRow(sub, 3);
            col.Children.Add(sub);
            Children.Add(col);
        }
    }
}
