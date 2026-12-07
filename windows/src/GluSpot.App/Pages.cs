using System.Globalization;
using GluSpot.Core.Colors;
using GluSpot.Core.Net;
using GluSpot.Core.Settings;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using FontWeight = global::Windows.UI.Text.FontWeight;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>A row of choices in a soft capsule (SwiftUI's segmented picker).</summary>
public sealed partial class Segmented : Grid
{
    private readonly List<Grid> _parts = [];
    private int _index;

    public Segmented(string[] labels, int index, Action<int> changed)
    {
        _index = index;
        CornerRadius = new CornerRadius(8);
        Padding = new Thickness(2);
        Background = Ink.Fill(7);
        HorizontalAlignment = HorizontalAlignment.Left;
        var row = new Grid();
        for (var i = 0; i < labels.Length; i++)
        {
            var at = i;
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var part = new Grid { CornerRadius = new CornerRadius(6), Padding = new Thickness(12, 4, 12, 4), MinWidth = 56 };
            var t = Ui.Text(labels[i], 13);
            t.HorizontalAlignment = HorizontalAlignment.Center;
            part.Children.Add(t);
            part.Tapped += (_, _) =>
            {
                if (at == _index) return;
                _index = at;
                Paint();
                changed(at);
            };
            Grid.SetColumn(part, i);
            row.Children.Add(part);
            _parts.Add(part);
        }
        Children.Add(row);
        Paint();
        Ink.Changed += Paint;
    }

    private void Paint()
    {
        for (var i = 0; i < _parts.Count; i++)
            _parts[i].Background = i == _index
                ? new SolidColorBrush(Ink.Dark ? Color.FromArgb(255, 99, 99, 104) : Colors.White)
                : new SolidColorBrush(Colors.Transparent);
    }
}

/// <summary>The Mac's grouped form: sections as soft rounded cards, rows split by hairlines.</summary>
public static class Form
{
    public static StackPanel Section(string? header, UIElement[] rows, string? footer = null)
    {
        var s = new StackPanel { Spacing = 6 };
        if (header is not null)
        {
            var h = Ui.Text(header, 13, FontWeights.SemiBold, Ink.Secondary);
            h.Margin = new Thickness(10, 0, 0, 0);
            s.Children.Add(h);
        }
        var card = new StackPanel();
        var first = true;
        foreach (var r in rows)
        {
            if (!first) card.Children.Add(new Border { Height = 1, Background = Ink.Fill(8), Margin = new Thickness(10, 0, 10, 0) });
            first = false;
            card.Children.Add(r);
        }
        s.Children.Add(new Border { CornerRadius = new CornerRadius(10), Background = Ink.Fill(4), BorderBrush = Ink.Fill(6), BorderThickness = new Thickness(1), Child = card });
        if (footer is not null)
        {
            var f = Ui.Text(footer, 12, null, Ink.Secondary, 4);
            f.Margin = new Thickness(10, 0, 10, 0);
            s.Children.Add(f);
        }
        return s;
    }

    /// <summary>A row: a label (and a note under it) on the left, a control on the right.</summary>
    public static Grid Row(string label, UIElement? control, string? note = null)
    {
        var g = new Grid { Padding = new Thickness(10, 8, 10, 8), MinHeight = 38, ColumnSpacing = 12 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(Ui.Text(label, 13));
        if (note is not null) words.Children.Add(Ui.Text(note, 11, null, Ink.Secondary, 4));
        g.Children.Add(words);
        if (control is FrameworkElement c)
        {
            c.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(c, 1);
            g.Children.Add(c);
        }
        return g;
    }

    /// <summary>A whole-width row of anything.</summary>
    public static Border Block(UIElement child) => new() { Padding = new Thickness(10, 8, 10, 10), Child = child };

    public static ToggleSwitch Switch(bool on, Action<bool> changed)
    {
        var t = new ToggleSwitch { IsOn = on, OnContent = "", OffContent = "", MinWidth = 0 };
        Ui.Tinted(t);
        t.Toggled += (_, _) => changed(t.IsOn);
        return t;
    }
}

/// <summary>推荐 (HomePage): the greeting, the account, the feature cards packed on the grid, then the rows of covers.</summary>
public sealed partial class HomePage : Grid
{
    private const double Cell = 130;
    private readonly ScrollViewer _scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
    private readonly StackPanel _column = new() { Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center };
    private readonly Canvas _cards = new();
    private readonly StackPanel _lists = new() { Spacing = 8 };
    private readonly StackPanel _account = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    private readonly Grid _signIn = new();
    private FeatureCard? _daily, _fm;
    private IReadOnlyList<Playlist> _recommended = [];
    private IReadOnlyList<Song> _roam = [];
    private bool _shuffling;
    private double _width;

    public HomePage()
    {
        _column.Padding = new Thickness(0, ListScaffold.TopInset + 8, 0, 12);
        var head = new Grid { Height = 44, Padding = new Thickness(4, 0, 4, 0) };
        head.Children.Add(Ui.Text(Greeting(), 32, FontWeights.Bold));
        _column.Children.Add(head);
        _account.Margin = new Thickness(4, 0, 4, 0);
        _column.Children.Add(_account);
        _column.Children.Add(_signIn);
        _column.Children.Add(_cards);
        _column.Children.Add(_lists);
        _scroll.Content = _column;
        Children.Add(_scroll);
        SizeChanged += (_, e) =>
        {
            var w = Math.Max(120, Math.Min(e.NewSize.Width - 48, 1180));
            if (Math.Abs(w - _width) < 1) return;
            _width = w;
            Build();
        };
        Loaded += (_, _) => { App.History.Changed += OnHistory; Build(); };
        Unloaded += (_, _) => App.History.Changed -= OnHistory;
    }

    private void OnHistory(object? sender, EventArgs e) => DispatcherQueue.TryEnqueue(BuildLists);

    private static string Greeting() => DateTime.Now.Hour switch
    {
        >= 5 and <= 10 => "早上好",
        >= 11 and <= 13 => "中午好",
        >= 14 and <= 17 => "下午好",
        _ => "晚上好",
    };

    private int Cols => Math.Max(4, (int)((_width + 12) / (Cell + 12)));
    private double CellSize => (_width - 12 * (Cols - 1)) / Cols;

    /// <summary>Called when the account changes and after loading: everything that depends on it.</summary>
    public async void Reload()
    {
        Build();
        if (App.Account is null) return;
        try
        {
            _recommended = await App.Netease.RecommendedPlaylistsAsync();
            BuildLists();
        }
        catch (NcmException) { }
        try
        {
            var daily = await App.Netease.DailySongsAsync();
            _daily?.SetArts(daily.Select(s => s.ArtworkUrl).Where(a => a.Length > 0).Take(5).ToList());
        }
        catch (NcmException) { }
        try
        {
            _roam = await App.Netease.PersonalFmAsync();
            _fm?.SetArts(_roam.Select(s => s.ArtworkUrl).Where(a => a.Length > 0).Take(5).ToList());
        }
        catch (NcmException) { }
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
            var b = Ui.Bordered("", "登录网易云音乐", () => App.Window?.Login(), true);
            b.Padding = new Thickness(20, 10, 20, 10);
            b.Margin = new Thickness(0, 4, 0, 4);
            _signIn.Children.Add(b);
        }
        BuildCards();
        BuildLists();
    }

    private void BuildCards()
    {
        _cards.Children.Clear();
        if (App.Account is null) { _cards.Height = 0; return; }
        var span = 4 * CellSize + 36;
        var tall = 2 * CellSize + 12;
        _daily = new FeatureCard("每日推荐", "根据你的口味，每天 6:00 更新", (new Rgb(1, 0.36, 0.478), new Rgb(0.69, 0.188, 0.43)), "网",
            () => App.Window?.Open(ListPages.Daily()));
        _fm = new FeatureCard("网易云漫游", "风格：默认", (new Rgb(0.227, 0.482, 0.835), new Rgb(0.106, 0.165, 0.42)), "网", PlayRoam);
        if (_roam.Count > 0) _fm.SetArts(_roam.Select(s => s.ArtworkUrl).Where(x => x.Length > 0).Take(5).ToList());
        var (spots, height) = BlockPacking.Place([(4, tall), (4, tall)], Cols, 12);
        var cards = new[] { _daily, _fm };
        for (var i = 0; i < 2; i++)
        {
            cards[i].Width = Math.Min(span, _width);
            cards[i].Height = tall;
            Canvas.SetLeft(cards[i], spots[i].Col * (CellSize + 12));
            Canvas.SetTop(cards[i], spots[i].Top);
            _cards.Children.Add(cards[i]);
        }
        _cards.Height = height;
    }

    private async void PlayRoam()
    {
        try
        {
            var songs = _roam.Count > 0 ? _roam : await App.Netease.PersonalFmAsync();
            _roam = [];
            if (songs.Count > 0) await App.Playback.PlayAsync(songs, 0);
            _roam = await App.Netease.PersonalFmAsync();
            _fm?.SetArts(_roam.Select(s => s.ArtworkUrl).Where(x => x.Length > 0).Take(5).ToList());
        }
        catch (NcmException e) { App.Window?.ShowError(e.Message); }
    }

    private void BuildLists()
    {
        if (_width <= 0) return;
        _lists.Children.Clear();
        var size = Math.Max(112, Math.Min(210, CellSize * 1.55));
        if (App.Account is not null)
        {
            var head = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            head.Children.Add(Ui.Text("推荐歌单", 20, FontWeights.Bold));
            head.Children.Add(Ui.Tag("netease:"));
            var title = new Grid { Margin = new Thickness(0, 12, 0, 0) };
            title.Children.Add(head);
            var more = new HyperlinkButton { Content = "换一批", HorizontalAlignment = HorizontalAlignment.Right, Foreground = Ink.Accent, FontSize = 14 };
            more.Click += async (_, _) => await Shuffle();
            title.Children.Add(more);
            _lists.Children.Add(title);
            if (_recommended.Count == 0) _lists.Children.Add(new CatLoader { Width = 72, Height = 72, Margin = new Thickness(0, 24, 0, 24) });
            else _lists.Children.Add(Stack(_recommended.Select(p => new StackItem(p.ArtworkUrl, p.Title, $"{p.TrackCount} 首", () => App.Window?.Open(ListPages.Playlist(p)))).ToList(), size));
        }
        var recent = App.History.Entries.Take(20).Select(e => e.Song).ToList();
        Shelf("最近播放", recent, size);
        Shelf("再听一次", App.History.Again, size);
    }

    private UIElement Stack(IReadOnlyList<StackItem> items, double size) =>
        new CoverStack(items, size) { Width = _width + 32, Margin = new Thickness(-16, 0, -16, 0) };

    private void Shelf(string name, IReadOnlyList<Song> songs, double size)
    {
        var head = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 12, 0, 0) };
        head.Children.Add(Ui.Text(name, 20, FontWeights.Bold));
        head.Children.Add(Ui.Tag("local"));
        _lists.Children.Add(head);
        if (songs.Count == 0)
        {
            var t = Ui.Text("播放过的歌曲将显示在这里", 13, null, Ink.Secondary);
            t.Margin = new Thickness(0, 8, 0, 8);
            _lists.Children.Add(t);
            return;
        }
        _lists.Children.Add(Stack(songs.Select((s, i) => new StackItem(s.ArtworkUrl, s.Title, s.Artist, () => _ = App.Playback.PlayAsync(songs, i))).ToList(), size));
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
            if (pool.Count > 0) { _recommended = pool; BuildLists(); }
        }
        catch (NcmException e) { App.Window?.ShowError(e.Message); }
        finally { _shuffling = false; }
    }
}

/// <summary>歌单 (MacListsPage): the account's playlists as covers, then 播放历史. The … menu sets the cover size.</summary>
public sealed partial class ListsPage : Grid
{
    private readonly StackPanel _column = new() { Spacing = 16, Padding = new Thickness(24, ListScaffold.TopInset + 12, 24, 12) };
    private readonly Grid _grid = new() { ColumnSpacing = 18, RowSpacing = 20 };
    private IReadOnlyList<Playlist> _lists = [];
    private double _width;

    public ListsPage()
    {
        var header = new Grid();
        header.Children.Add(Ui.Text("歌单", 30, FontWeights.Bold));
        var menu = new MenuFlyout();
        foreach (var (label, cols) in new[] { ("大", 2), ("中", 3), ("小", 4) })
        {
            var item = new RadioMenuFlyoutItem { Text = label, GroupName = "size", IsChecked = Cols == cols };
            item.Click += (_, _) => { App.Settings.SetDouble(SettingKeys.ListCols, cols); App.Settings.Save(); Lay(); };
            menu.Items.Add(item);
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var (label, style) in new[] { ("歌单封面", "cover"), ("歌曲堆叠", "albums"), ("歌单 + 歌曲", "mix") })
        {
            var item = new RadioMenuFlyoutItem { Text = label, GroupName = "cover", IsChecked = CoverStyle == style };
            item.Click += (_, _) => { App.Settings.SetString(SettingKeys.ListCover, style); App.Settings.Save(); Lay(); };
            menu.Items.Add(item);
        }
        var more = new Button { Content = new FontIcon { Glyph = "", FontSize = 14 }, Flyout = menu, HorizontalAlignment = HorizontalAlignment.Right, CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 6, 10, 6) };
        header.Children.Add(more);
        _column.Children.Add(header);
        _column.Children.Add(_grid);
        Children.Add(new ScrollViewer { Content = _column, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden });
        SizeChanged += (_, e) => { _width = e.NewSize.Width - 48; Lay(); };
    }

    private static int Cols => (int)(App.Settings.GetDouble(SettingKeys.ListCols) ?? 3);
    private static string CoverStyle => App.Settings.GetString(SettingKeys.ListCover) ?? "cover";

    /// <summary>The first different covers of each list's songs, for the stacked styles; fetched once a run.</summary>
    private static readonly Dictionary<string, IReadOnlyList<string>> SongArts = [];

    public async void Reload()
    {
        _lists = [];
        Lay();
        if (App.Account is not { } a) return;
        try
        {
            _lists = await App.Netease.PlaylistsAsync(a.UserId);
            Lay();
        }
        catch (NcmException e) { App.Window?.ShowError(e.Message); }
    }

    private void Lay()
    {
        if (_width <= 0) return;
        _grid.Children.Clear();
        _grid.RowDefinitions.Clear();
        _grid.ColumnDefinitions.Clear();
        if (_column.Children.Count > 2) _column.Children.RemoveAt(2);
        if (App.Account is null)
            _column.Children.Add(new EmptyNote("登录后，你的歌单会在这里", ("登录网易云音乐", () => App.Window?.Login())));
        // An adaptive grid: as many columns of at least this width as fit.
        var min = Cols switch { 2 => 230.0, 4 => 140.0, _ => 175.0 };
        var n = Math.Max(1, (int)((_width + 18) / (min + 18)));
        var side = Math.Min(300, (_width - 18 * (n - 1)) / n);
        for (var c = 0; c < n; c++) _grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(side) });
        var tiles = _lists.Select(p => Tile(p.Title, $"{p.TrackCount} 首", p.ArtworkUrl, side, () => App.Window?.Open(ListPages.Playlist(p)), p)).ToList();
        var heard = App.History.Entries;
        tiles.Add(Tile("播放历史", $"{heard.Count} 首", heard.FirstOrDefault()?.Song.ArtworkUrl ?? "", side, () => App.Window?.Open(ListPages.History()), null));
        for (var i = 0; i < tiles.Count; i++)
        {
            if (i % n == 0) _grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetRow(tiles[i], i / n);
            Grid.SetColumn(tiles[i], i % n);
            _grid.Children.Add(tiles[i]);
        }
    }

    private static async Task LoadArts(string id, Action<IReadOnlyList<string>> done)
    {
        try
        {
            var songs = await App.Netease.PlaylistTracksAsync(id);
            var arts = songs.Select(x => x.ArtworkUrl).Where(a => !string.IsNullOrEmpty(a)).Distinct().Take(4).ToList();
            SongArts[id] = arts;
            done(arts);
        }
        catch (NcmException) { }
        catch (HttpRequestException) { }
    }

    /// <summary>A cover, the name on two lines and the count.</summary>
    private static StackPanel Tile(string title, string sub, string art, double side, Action open, Playlist? p)
    {
        var s = new StackPanel { Spacing = 4, Background = new SolidColorBrush(Colors.Transparent) };
        var c = new Grid { Width = side, Height = side };
        var single = new CoverView(art, 14, 400);
        c.Children.Add(single);
        if (p is not null && CoverStyle != "cover")
        {
            void Show(IReadOnlyList<string> arts)
            {
                var stack = CoverStyle == "albums" ? (arts.Count == 0 ? [art] : arts.ToList()) : new[] { art }.Concat(arts).Where(a => a.Length > 0).Take(3).ToList();
                if (stack.Count < 2) return;
                c.Children.Remove(single);
                c.Children.Insert(0, new StackedCovers(stack, side));
            }
            if (SongArts.TryGetValue(p.Id, out var known)) Show(known);
            else _ = LoadArts(p.Id, Show);
        }
        if (p is not null)
        {
            var mark = Ui.Marks(["netease"]);
            mark.HorizontalAlignment = HorizontalAlignment.Right;
            mark.VerticalAlignment = VerticalAlignment.Bottom;
            mark.Margin = new Thickness(6);
            c.Children.Add(mark);
        }
        s.Children.Add(c);
        var t = Ui.Text(title, 14, null, null, 2);
        t.Height = 38;
        s.Children.Add(t);
        s.Children.Add(Ui.Text(sub, 12, null, Ink.Secondary));
        Ui.Pressable(s, open);
        if (p is not null)
        {
            var menu = new MenuFlyout();
            var o = new MenuFlyoutItem { Text = "打开" };
            o.Click += (_, _) => open();
            var play = new MenuFlyoutItem { Text = "播放" };
            play.Click += async (_, _) =>
            {
                try
                {
                    var songs = await App.Netease.PlaylistTracksAsync(p.Id);
                    if (songs.Count > 0) await App.Playback.PlayAsync(songs, 0);
                }
                catch (NcmException e) { App.Window?.ShowError(e.Message); }
            };
            menu.Items.Add(o);
            menu.Items.Add(play);
            s.ContextFlyout = menu;
        }
        return s;
    }
}

/// <summary>搜索 (MacSearchPage): the field drops down under the tab bar; results as you type; the best match large, then
/// the rest; a song plays right after the current one. Recent searches when the field is empty.</summary>
public sealed partial class SearchPage : Grid
{
    private readonly TextBox _field = new()
    {
        PlaceholderText = "歌曲、歌手、专辑", FontSize = 20, BorderThickness = new Thickness(0), Background = new SolidColorBrush(Colors.Transparent),
        Padding = new Thickness(0), VerticalAlignment = VerticalAlignment.Center,
    };
    private readonly StackPanel _column = new() { Spacing = 14, Padding = new Thickness(24, ListScaffold.TopInset + 12, 24, 12) };
    private readonly StackPanel _body = new() { Spacing = 14 };
    private readonly ProgressRing _busy = new() { Width = 16, Height = 16, IsActive = false };
    private readonly Button _clear;
    private CancellationTokenSource? _typing;
    private bool _editing;

    public SearchPage()
    {
        _column.Children.Add(Ui.Text("搜索", 30, FontWeights.Bold));
        Ui.Bare(_field);
        var row = new Grid { ColumnSpacing = 8, Padding = new Thickness(12) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.Children.Add(new FontIcon { Glyph = "", FontSize = 16, Foreground = Ink.Secondary, VerticalAlignment = VerticalAlignment.Center });
        Grid.SetColumn(_field, 1);
        row.Children.Add(_field);
        _clear = new Button { Content = new FontIcon { Glyph = "", FontSize = 14 }, Background = new SolidColorBrush(Colors.Transparent), BorderThickness = new Thickness(0), Padding = new Thickness(4), Visibility = Visibility.Collapsed };
        _clear.Click += (_, _) => _field.Text = "";
        var right = new Grid();
        right.Children.Add(_busy);
        right.Children.Add(_clear);
        Grid.SetColumn(right, 2);
        row.Children.Add(right);
        var field = Glass.Make(row, 26);
        // Comes down from under the tab bar.
        field.Translation = new System.Numerics.Vector3(0, -30, 0);
        field.Opacity = 0;
        field.TranslationTransition = new Vector3Transition { Duration = TimeSpan.FromMilliseconds(380) };
        field.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(300) };
        _column.Children.Add(field);
        _column.Children.Add(Ui.Text("搜索网易云音乐的歌曲", 12, null, Ink.Secondary));
        _column.Children.Add(_body);
        Children.Add(new ScrollViewer { Content = _column, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden });
        _field.TextChanged += (_, _) => Typed();
        _field.KeyDown += (_, e) => { if (e.Key == global::Windows.System.VirtualKey.Enter) Remember(); };
        Loaded += (_, _) =>
        {
            field.Translation = System.Numerics.Vector3.Zero;
            field.Opacity = 1;
            DispatcherQueue.TryEnqueue(() => _field.Focus(FocusState.Programmatic));
        };
        ShowIdle();
    }

    public void FocusField() => _field.Focus(FocusState.Keyboard);

    public void Query(string text)
    {
        _field.Text = text;
        Remember();
    }

    private static List<string> History =>
        (App.Settings.GetString(SettingKeys.SearchHistory) ?? "").Split('\n', StringSplitOptions.RemoveEmptyEntries).ToList();

    private void Remember()
    {
        var q = _field.Text.Trim();
        if (q.Length == 0) return;
        var list = new[] { q }.Concat(History.Where(h => h != q)).Take(12);
        App.Settings.SetString(SettingKeys.SearchHistory, string.Join('\n', list));
        App.Settings.Save();
    }

    private async void Typed()
    {
        _typing?.Cancel();
        var cts = _typing = new CancellationTokenSource();
        var q = _field.Text.Trim();
        _clear.Visibility = q.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (q.Length == 0) { _busy.IsActive = false; ShowIdle(); return; }
        try { await Task.Delay(350, cts.Token); } catch (OperationCanceledException) { return; }
        _busy.IsActive = true;
        _clear.Visibility = Visibility.Collapsed;
        _body.Children.Clear();
        _body.Children.Add(new SkeletonRows(8) { Margin = new Thickness(0, 8, 0, 0) });
        try
        {
            var songs = await App.Netease.SearchAsync(q, cts.Token);
            if (cts.IsCancellationRequested) return;
            ShowResults(q, songs);
        }
        catch (OperationCanceledException) { }
        catch (NcmException e)
        {
            _body.Children.Clear();
            _body.Children.Add(new EmptyNote(e.Message));
        }
        finally
        {
            if (!cts.IsCancellationRequested)
            {
                _busy.IsActive = false;
                _clear.Visibility = Visibility.Visible;
            }
        }
    }

    private void Play(Song s)
    {
        Remember();
        if (App.Playback.Current is null) _ = App.Playback.PlayAsync(new[] { s }, 0);
        else _ = PlayNow(s);
    }

    private static async Task PlayNow(Song s)
    {
        await App.Playback.PlayNextAsync(s);
        await App.Playback.NextAsync();
    }

    private void ShowResults(string q, IReadOnlyList<Song> songs)
    {
        _body.Children.Clear();
        if (songs.Count == 0) { _body.Children.Add(new EmptyNote($"没有找到「{q}」")); return; }
        _body.Children.Add(Best(songs[0], q));
        var rest = songs.Skip(1).ToList();
        if (rest.Count > 0) _body.Children.Add(new SongTable(rest, playOne: Play));
    }

    /// <summary>最佳匹配: the first result, large, with a round play button.</summary>
    private Grid Best(Song s, string q)
    {
        var g = new Grid { Padding = new Thickness(12), ColumnSpacing = 14, CornerRadius = new CornerRadius(22), Background = Ink.Fill(6) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var c = new CoverView(s.ArtworkUrl, 14, 240) { Width = 84, Height = 84 };
        g.Children.Add(c);
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        var label = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        label.Children.Add(Ui.Text("最佳匹配", 12, null, Ink.Secondary));
        label.Children.Add(Ui.Marks(["netease"]));
        words.Children.Add(label);
        words.Children.Add(Marked(s.Title, q, 19, FontWeights.Bold, Ink.Primary, 2));
        words.Children.Add(Marked(s.Artist, q, 14, FontWeights.Normal, Ink.Secondary, 1));
        Grid.SetColumn(words, 1);
        g.Children.Add(words);
        var play = new Grid { Width = 42, Height = 42, CornerRadius = new CornerRadius(21), Background = Ink.Accent, VerticalAlignment = VerticalAlignment.Center };
        var glyph = Ui.Glyph(IslandGlyphs.Kind.Play, 15, Ink.White);
        glyph.HorizontalAlignment = HorizontalAlignment.Center;
        glyph.VerticalAlignment = VerticalAlignment.Center;
        glyph.Margin = new Thickness(3, 0, 0, 0);
        play.Children.Add(glyph);
        Grid.SetColumn(play, 2);
        g.Children.Add(play);
        Ui.Pressable(g, () => Play(s));
        return g;
    }

    /// <summary>The parts that match the query's words, in the accent and bold.</summary>
    private static TextBlock Marked(string text, string q, double size, FontWeight weight, Brush ink, int lines)
    {
        var t = Ui.Text("", size, weight, ink, lines);
        var words = q.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var at = 0;
        while (at < text.Length)
        {
            var hit = words.Select(w => (w, i: text.IndexOf(w, at, StringComparison.OrdinalIgnoreCase))).Where(x => x.i >= 0).OrderBy(x => x.i).FirstOrDefault();
            if (hit.w is null) { t.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = text[at..] }); break; }
            if (hit.i > at) t.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = text[at..hit.i] });
            t.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = text.Substring(hit.i, hit.w.Length), Foreground = Ink.Accent, FontWeight = FontWeights.Bold });
            at = hit.i + hit.w.Length;
        }
        return t;
    }

    /// <summary>Recent searches; deleting is a mode of its own, so a click never removes one by accident.</summary>
    private void ShowIdle()
    {
        _body.Children.Clear();
        var history = History;
        if (history.Count == 0)
        {
            _body.Children.Add(Ui.Text("输入歌名、歌手或专辑，边打边搜；点一首歌会排在正在播放的后面。", 14, null, Ink.Secondary, 3));
            return;
        }
        var head = new Grid();
        head.Children.Add(Ui.Text("最近搜索", 17, FontWeights.Bold));
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, HorizontalAlignment = HorizontalAlignment.Right };
        if (_editing)
        {
            var all = new HyperlinkButton { Content = "全部清除", Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 59, 48)) };
            all.Click += async (_, _) =>
            {
                var ask = new ContentDialog
                {
                    XamlRoot = XamlRoot, Title = "清除全部搜索记录？", Content = "最近搜索会全部删除，无法恢复。",
                    PrimaryButtonText = "清除", CloseButtonText = "取消", DefaultButton = ContentDialogButton.Close,
                };
                if (await ask.ShowAsync() != ContentDialogResult.Primary) return;
                App.Settings.SetString(SettingKeys.SearchHistory, "");
                App.Settings.Save();
                _editing = false;
                ShowIdle();
            };
            buttons.Children.Add(all);
        }
        var edit = new HyperlinkButton { Content = _editing ? "完成" : "编辑", Foreground = Ink.Accent, FontWeight = FontWeights.SemiBold };
        edit.Click += (_, _) => { _editing = !_editing; ShowIdle(); };
        buttons.Children.Add(edit);
        head.Children.Add(buttons);
        _body.Children.Add(head);
        var lines = new StackPanel { Spacing = 8 };
        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        lines.Children.Add(line);
        var used = 0.0;
        var room = Math.Max(300, ActualWidth - 48);
        foreach (var h in history)
        {
            var chip = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Padding = new Thickness(14, 8, 14, 8), CornerRadius = new CornerRadius(17), Background = Ink.Fill(7) };
            var label = Ui.Text(h, 14);
            label.MaxWidth = 240;
            chip.Children.Add(label);
            if (_editing) chip.Children.Add(new FontIcon { Glyph = "", FontSize = 14, Opacity = 0.5 });
            var text = h;
            Ui.Pressable(chip, () =>
            {
                if (_editing)
                {
                    App.Settings.SetString(SettingKeys.SearchHistory, string.Join('\n', History.Where(x => x != text)));
                    App.Settings.Save();
                    ShowIdle();
                }
                else _field.Text = text;
            });
            var guess = Math.Min(240, h.Length * 15) + 28 + (_editing ? 20 : 0) + 8;
            if (used + guess > room && line.Children.Count > 0)
            {
                line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
                lines.Children.Add(line);
                used = 0;
            }
            line.Children.Add(chip);
            used += guess;
        }
        _body.Children.Add(lines);
        if (_editing) _body.Children.Add(Ui.Text("点一条即可删除", 12, null, Ink.Secondary));
    }
}

/// <summary>我的 (MacMePage): who is signed in and how long was heard, history, then the settings in the phone's sections;
/// on a wide window the cat rests on the right.</summary>
public sealed partial class MePage : Grid
{
    private readonly StackPanel _form = new() { Spacing = 20, Padding = new Thickness(24, 12, 24, 24) };
    private readonly ScrollViewer _scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    private readonly StackPanel _side = new() { Spacing = 14, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
    private TextBlock? _hours;

    public MePage()
    {
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0) });
        var page = new StackPanel { Padding = new Thickness(0, ListScaffold.TopInset, 0, 0) };
        var title = Ui.Text("我的", 30, FontWeights.Bold);
        title.Margin = new Thickness(24, 12, 24, 0);
        page.Children.Add(title);
        page.Children.Add(_form);
        _scroll.Content = page;
        Children.Add(_scroll);
        _side.Children.Add(new CatIdle { Width = 220, Height = 220 });
        var name = Ui.Text("GluSpot", 20, FontWeights.Bold);
        name.HorizontalAlignment = HorizontalAlignment.Center;
        _side.Children.Add(name);
        var version = Ui.Text("版本 6.53", 12, null, Ink.Secondary);
        version.HorizontalAlignment = HorizontalAlignment.Center;
        _side.Children.Add(version);
        Grid.SetColumn(_side, 1);
        Children.Add(_side);
        SizeChanged += (_, e) =>
        {
            var wide = e.NewSize.Width >= 820;
            ColumnDefinitions[0].Width = wide ? new GridLength(Math.Min(640, e.NewSize.Width * 0.58)) : new GridLength(1, GridUnitType.Star);
            ColumnDefinitions[1].Width = wide ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
            _side.Visibility = wide ? Visibility.Visible : Visibility.Collapsed;
        };
        Build();
    }

    public void Build()
    {
        _form.Children.Clear();
        var a = App.Account;
        var account = new Grid { Padding = new Thickness(10, 8, 10, 8), ColumnSpacing = 14 };
        account.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        account.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        account.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        account.Children.Add(new CoverView(a?.AvatarUrl ?? "", 22, 120) { Width = 44, Height = 44 });
        var who = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        who.Children.Add(Ui.Text(a?.Nickname ?? "未登录", 15, FontWeights.Bold));
        who.Children.Add(Ui.Text("网易云音乐", 12, null, Ink.Secondary));
        Grid.SetColumn(who, 1);
        account.Children.Add(who);
        var act = a is null
            ? new Button { Content = "登录" }
            : new Button { Content = "退出", Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 59, 48)) };
        act.VerticalAlignment = VerticalAlignment.Center;
        act.Click += (_, _) => { if (App.Account is null) App.Window?.Login(); else App.Window?.Logout(); };
        Grid.SetColumn(act, 2);
        account.Children.Add(act);
        _form.Children.Add(Form.Section(null, [account, Listened()]));

        var history = Form.Row("播放历史", Ui.Text($"{App.History.Entries.Count} 首", 13, null, Ink.Secondary));
        history.Background = new SolidColorBrush(Colors.Transparent);
        Ui.Pressable(history, () => App.Window?.Open(ListPages.History()));
        _form.Children.Add(Form.Section(null, [history]));
        _form.Children.Add(Playing());
        _form.Children.Add(LookStyle());

        _form.Children.Add(Look());
        _form.Children.Add(Island());
        _form.Children.Add(Form.Section("歌词", [Form.Row("歌词翻译", Form.Switch(App.Settings.ShowTranslation, on =>
        {
            App.Settings.ShowTranslation = on;
            App.Settings.Save();
            App.Window?.Restyle();
        }), "在每行歌词下方显示翻译")]));
        var file = Ui.Text(GluSpot.Windows.AppFolders.SettingsFile, 12, null, Ink.Secondary, 3);
        file.IsTextSelectionEnabled = true;
        _form.Children.Add(Form.Section("设置文件", [Form.Block(file)]));
    }

    /// <summary>GluSpot 听歌时长, by the hour or the minute, and how it splits between platforms.</summary>
    /// <summary>界面风格, a choice only the Windows version has: the hand-drawn glass of the Mac, or Windows' own Fluent.</summary>
    private static StackPanel LookStyle()
    {
        var pick = new Segmented(["玻璃", "Fluent"], Glass.Fluent ? 1 : 0, i =>
        {
            App.Settings.SetString(SettingKeys.UiStyle, i == 1 ? "fluent" : "glass");
            App.Settings.Save();
            Glass.Fluent = i == 1;
        });
        return Form.Section("界面风格 · Windows 专有", [Form.Row("风格", pick, "玻璃：和 Mac 版一致的液态玻璃；Fluent：Windows 11 原生的亚克力卡片")]);
    }

    /// <summary>播放: 音质, as the Mac's picker; NetEase gives what the account and the song allow.</summary>
    private static StackPanel Playing()
    {
        var levels = Quality.Levels;
        var current = App.Settings.GetString(SettingKeys.Quality) ?? "exhigh";
        var box = new ComboBox { MinWidth = 120 };
        foreach (var (_, label) in levels) box.Items.Add(label);
        box.SelectedIndex = Math.Max(0, Array.FindIndex(levels, l => l.Key == current));
        box.SelectionChanged += (_, _) =>
        {
            if (box.SelectedIndex < 0) return;
            var key = levels[box.SelectedIndex].Key;
            App.Settings.SetString(SettingKeys.Quality, key);
            App.Settings.Save();
            App.Playback.Level = key;
        };
        return Form.Section("播放", [Form.Row("音质", box)], "网易云按会员等级和版权给出实际音质；播放页显示实际拿到的音质。");
    }

    private Grid Listened()
    {
        var unit = App.Settings.GetString(SettingKeys.ListenUnit) ?? "hours";
        var g = new Grid { Padding = new Thickness(10, 8, 10, 10) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var col = new StackPanel { Spacing = 2 };
        col.Children.Add(Ui.Text("GluSpot 听歌时长", 12, null, Ink.Secondary));
        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        _hours = Ui.Text("", 30, FontWeights.Bold);
        line.Children.Add(_hours);
        var u = Ui.Text(unit == "hours" ? "小时" : "分钟", 14, FontWeights.SemiBold);
        u.VerticalAlignment = VerticalAlignment.Bottom;
        u.Margin = new Thickness(0, 0, 0, 5);
        line.Children.Add(u);
        col.Children.Add(line);
        var ms = App.History.ListenMs;
        var parts = new[] { ("netease", "网易云"), ("qq", "QQ 音乐"), ("other", "其他") }
            .Where(p => ms.TryGetValue(p.Item1, out var v) && v > 0)
            .Select(p => string.Format(CultureInfo.InvariantCulture, "{0} {1:0.0} 小时", p.Item2, ms[p.Item1] / 3_600_000.0)).ToList();
        col.Children.Add(Ui.Text(parts.Count == 0 ? "开始播放后将在此累计" : string.Join(" · ", parts), 12, null, Ink.Secondary));
        g.Children.Add(col);
        var pick = new Segmented(["小时", "分钟"], unit == "hours" ? 0 : 1, i =>
        {
            App.Settings.SetString(SettingKeys.ListenUnit, i == 0 ? "hours" : "minutes");
            App.Settings.Save();
            Build();
        });
        pick.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(pick, 1);
        g.Children.Add(pick);
        Tick();
        return g;
    }

    /// <summary>The live total, on the window's clock.</summary>
    public void Tick()
    {
        if (_hours is null) return;
        var total = App.History.TotalMs;
        _hours.Text = (App.Settings.GetString(SettingKeys.ListenUnit) ?? "hours") == "hours"
            ? (total / 3_600_000.0).ToString("0.0", CultureInfo.InvariantCulture)
            : (total / 60_000).ToString(CultureInfo.InvariantCulture);
    }

    private StackPanel Look()
    {
        var s = App.Settings;
        var solid = s.Background != BackgroundStyle.Dynamic;
        var rows = new List<UIElement>
        {
            Form.Row("背景样式", new Segmented(["纯色", "灵动"], solid ? 0 : 1, i =>
            {
                var want = i == 0;
                if (want != (s.Background != BackgroundStyle.Dynamic)) s.Background = want ? BackgroundStyle.SeaLevel : BackgroundStyle.Dynamic;
                s.Save();
                App.Window?.Restyle();
                Build();
            })),
        };
        if (solid)
        {
            rows.Add(Form.Row("随副歌变色", Form.Switch(s.Background == BackgroundStyle.SeaLevel, on =>
            {
                s.Background = on ? BackgroundStyle.SeaLevel : BackgroundStyle.SolidAlbum;
                s.Save();
                App.Window?.Restyle();
                Build();
            }), "副歌到来时背景转为第二种颜色，播放页显示海平面效果；关闭后是固定的封面色"));
            var sea = s.Background == BackgroundStyle.SeaLevel;
            var key = sea ? SettingKeys.SeaMix : SettingKeys.SolidMix;
            var mix = s.GetDouble(key) ?? (sea ? 0.4 : Tint.DefaultSolidMix);
            var value = Ui.Text("", 13, null, Ink.Secondary);
            void Label(double v) => value.Text = string.Format(CultureInfo.InvariantCulture, "黑/白 {0:0}%", v * 100);
            Label(mix);
            var slider = new Slider { Minimum = 0.1, Maximum = sea ? SeaColors.SeaMixMost : 0.9, StepFrequency = 0.01, Value = mix };
            Ui.Tinted(slider);
            slider.ValueChanged += (_, e) => { Label(e.NewValue); s.SetDouble(key, e.NewValue); s.Save(); App.Window?.Restyle(); };
            var block = new StackPanel { Spacing = 4 };
            var top = new Grid();
            top.Children.Add(Ui.Text("背景混色", 13));
            value.HorizontalAlignment = HorizontalAlignment.Right;
            top.Children.Add(value);
            block.Children.Add(top);
            block.Children.Add(slider);
            block.Children.Add(Ui.Text("封面颜色里混入主题的黑（深色）或白（浅色），混黑用白字、混白用黑字。随副歌变色单独调节，最多 40%。", 11, null, Ink.Secondary, 3));
            rows.Add(Form.Block(block));
        }
        rows.Add(Form.Block(Accent()));
        var theme = new ComboBox { MinWidth = 120 };
        foreach (var t in new[] { "跟随系统", "浅色", "深色" }) theme.Items.Add(t);
        theme.SelectedIndex = s.Theme switch { ThemeMode.Light => 1, ThemeMode.Dark => 2, _ => 0 };
        theme.SelectionChanged += (_, _) =>
        {
            s.Theme = theme.SelectedIndex switch { 1 => ThemeMode.Light, 2 => ThemeMode.Dark, _ => ThemeMode.System };
            s.Save();
            App.ApplyTheme();
        };
        rows.Add(Form.Row("主题", theme));
        return Form.Section("外观", rows.ToArray());
    }

    /// <summary>配色: follow the playing cover, or a colour of one's own from the swatches or the hue slider.</summary>
    private StackPanel Accent()
    {
        var s = App.Settings;
        int[] swatches = [0xFF3B30, 0xFF9500, 0xFFCC00, 0x34C759, 0x00C7BE, 0x30B0C7, 0x32ADE6, 0x007AFF, 0x5856D6, 0xAF52DE, 0xFF2D55, 0xA2845E];
        var custom = (s.GetString(SettingKeys.AccentMode) ?? "follow") == "custom";
        var now = (int)(s.GetDouble(SettingKeys.AccentColor) ?? 0x007AFF);
        var col = new StackPanel { Spacing = 10 };
        var top = new Grid();
        top.Children.Add(Ui.Text("配色", 13));
        var mode = new Segmented(["跟随封面", "自定义"], custom ? 1 : 0, i =>
        {
            s.SetString(SettingKeys.AccentMode, i == 1 ? "custom" : "follow");
            s.Save();
            App.Window?.Restyle();
            Build();
        });
        mode.HorizontalAlignment = HorizontalAlignment.Right;
        top.Children.Add(mode);
        col.Children.Add(top);
        var dots = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        foreach (var c in swatches)
        {
            var dot = new Grid { Width = 24, Height = 24, CornerRadius = new CornerRadius(12), Background = new SolidColorBrush(Ink.Ui(Rgb.FromHex(c))) };
            if (c == now) dot.Children.Add(new Border { CornerRadius = new CornerRadius(12), BorderBrush = Ink.Primary, BorderThickness = new Thickness(2.5) });
            var pick = c;
            Ui.Pressable(dot, () => Choose(pick));
            dots.Children.Add(dot);
        }
        col.Children.Add(dots);
        var hue = Math.Max(0, Rgb.FromHex(now).Hue);
        var hueTop = new Grid();
        hueTop.Children.Add(Ui.Text("色相", 13));
        var deg = Ui.Text(string.Format(CultureInfo.InvariantCulture, "{0:0}°", hue), 13, null, Ink.Secondary);
        deg.HorizontalAlignment = HorizontalAlignment.Right;
        hueTop.Children.Add(deg);
        col.Children.Add(hueTop);
        var slider = new Slider { Minimum = 0, Maximum = 359, Value = hue };
        Ui.Tinted(slider);
        slider.ValueChanged += (_, e) =>
        {
            var b = Rgb.FromHex(now);
            var c = Rgb.Hsv(e.NewValue, Math.Max(0.6, b.Saturation), Math.Max(0.75, b.Value));
            var (r, g, bl) = c.Bytes;
            deg.Text = string.Format(CultureInfo.InvariantCulture, "{0:0}°", e.NewValue);
            s.SetDouble(SettingKeys.AccentColor, r << 16 | g << 8 | bl);
            s.SetString(SettingKeys.AccentMode, "custom");
            s.Save();
            App.Window?.Restyle();
        };
        col.Children.Add(slider);
        col.Children.Add(Ui.Text(custom ? "按钮、开关、选中的标签都用这个颜色。" : "跟着正在播放的封面变色；没在放歌时用上面选的颜色。", 11, null, Ink.Secondary, 2));
        return col;

        void Choose(int c)
        {
            s.SetDouble(SettingKeys.AccentColor, c);
            s.SetString(SettingKeys.AccentMode, "custom");
            s.Save();
            App.Window?.Restyle();
            Build();
        }
    }

    private StackPanel Island()
    {
        var s = App.Settings;
        var places = new[] { IslandPlacement.Top, IslandPlacement.Free, IslandPlacement.Finder, IslandPlacement.Tasker };
        var current = s.IslandPlacement == IslandPlacement.Stick ? IslandPlacement.Tasker : s.IslandPlacement;
        var rows = new List<UIElement>
        {
            Form.Row("显示灵动岛", Form.Switch(s.IslandEnabled, on => { s.IslandEnabled = on; s.Save(); IslandWindow.Instance?.Refresh(); }),
                "主窗口在屏幕上时岛隐藏；最小化或关闭主窗口后岛出现，点岛上的封面回到窗口"),
            Form.Row("位置", new Segmented(["吸顶", "自由", "状态栏", "任务栏"], Array.IndexOf(places, current), i =>
            {
                IslandWindow.Instance?.SetPlace(places[i]);
                if (IslandWindow.Instance is null) { s.IslandPlacement = places[i]; s.Save(); }
            })),
            Form.Row("外观", new Segmented(["玻璃", "纯色"], s.IslandAppearance == IslandAppearance.Solid ? 1 : 0, i =>
            {
                s.IslandAppearance = i == 1 ? IslandAppearance.Solid : IslandAppearance.Glass;
                s.Save();
                IslandWindow.Instance?.Refresh();
            }), "纯色：整块用颜色一 / 颜色二，没有封面颜色时全黑，没有玻璃边"),
            Form.Row("随栏隐藏", Form.Switch(s.HideWithBar, on => { s.HideWithBar = on; s.Save(); IslandWindow.Instance?.Refresh(); }),
                "栏自动隐藏或全屏时跟着隐藏"),
            Form.Row("透明栏", Form.Switch(IslandWindow.Instance?.ClearBar ?? s.GetBool(SettingKeys.IslandClearBar, false), on =>
            {
                if (IslandWindow.Instance is { } island) island.SetClearBar(on);
                else { s.SetBool(SettingKeys.IslandClearBar, on); s.Save(); }
            }), IslandWindow.Instance?.Detected switch
            {
                GluSpot.Core.Island.BarTransparency.Clear => "自动检测：栏是透明的。检测只作建议，以你的选择为准。",
                GluSpot.Core.Island.BarTransparency.Translucent => "自动检测：栏是半透明的。检测只作建议，以你的选择为准。",
                GluSpot.Core.Island.BarTransparency.Solid => "自动检测：栏是不透明的。检测只作建议，以你的选择为准。",
                _ => "栏能透出桌面时打开。岛在状态栏或任务栏里时会检测，只作建议，以你的选择为准。",
            }),
        };
        return Form.Section("灵动岛", rows.ToArray());
    }
}
