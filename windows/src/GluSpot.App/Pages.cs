using System.Globalization;
using GluSpot.Core.Colors;
using GluSpot.Core.Library;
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
    private readonly List<TextBlock> _labels = [];
    /// <summary>The chosen part's plate: it slides to the part tapped on a spring, as the Mac's picker does.</summary>
    private readonly Border _thumb = new() { HorizontalAlignment = HorizontalAlignment.Left, IsHitTestVisible = false };
    private int _index;
    private bool _placed;

    public Segmented(string[] labels, int index, Action<int> changed)
    {
        _index = index;
        // Track and plate share one corner rule: capsules in glass, Windows 11's small corners in Fluent.
        Glass.Round(this, -1, 8);
        Glass.Round(_thumb, -1, 6);
        Padding = new Thickness(2);
        Background = Ink.Fill(7);
        HorizontalAlignment = HorizontalAlignment.Left;
        var row = new Grid();
        Grid.SetColumnSpan(_thumb, labels.Length);
        row.Children.Add(_thumb);
        for (var i = 0; i < labels.Length; i++)
        {
            var at = i;
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var part = new Grid { Padding = new Thickness(14, 4, 14, 4), MinWidth = 56, Background = new SolidColorBrush(Colors.Transparent) };
            var t = Ui.Text(labels[i], 13);
            t.HorizontalAlignment = HorizontalAlignment.Center;
            part.Children.Add(t);
            _labels.Add(t);
            part.Tapped += (_, _) =>
            {
                if (at == _index) return;
                _index = at;
                Place(true);
                Paint();
                changed(at);
            };
            Grid.SetColumn(part, i);
            Ui.Springy(part, 0.95f);
            row.Children.Add(part);
            _parts.Add(part);
        }
        Children.Add(row);
        row.SizeChanged += (_, _) => Place(_placed);
        Paint();
        Ink.Changed += Paint;
    }

    private void Place(bool animate)
    {
        if (_index < 0 || _index >= _parts.Count || _parts[_index].ActualWidth <= 0) return;
        var part = _parts[_index];
        _thumb.Width = part.ActualWidth;
        _thumb.Height = part.ActualHeight;
        var x = (float)part.TransformToVisual((UIElement)part.Parent).TransformPoint(default).X;
        var to = new System.Numerics.Vector3(x, 0, 0);
        if (animate) Motion.To(_thumb, "Translation", to, Spring.Compose(0.82, 300));
        else _thumb.Translation = to;
        _placed = true;
    }

    private void Paint()
    {
        _thumb.Background = new SolidColorBrush(Ink.Dark ? Color.FromArgb(255, 99, 99, 104) : Colors.White);
        for (var i = 0; i < _labels.Count; i++) _labels[i].FontWeight = i == _index ? FontWeights.SemiBold : FontWeights.Normal;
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

/// <summary>歌单 (MacListsPage): the account's playlists as covers, then 播放历史. The … menu sets the cover size.</summary>
public sealed partial class ListsPage : Grid
{
    private readonly StackPanel _column = new() { Spacing = 16, Padding = new Thickness(24, ListScaffold.TopInset + 12, 24, 12) };
    private readonly Grid _grid = new() { ColumnSpacing = 18, RowSpacing = 20 };
    private double _width;

    public ListsPage()
    {
        var header = new Grid();
        header.Children.Add(Ui.Text("歌单", 30, FontWeights.Bold));
        // Down from the … button, as the Mac's menus open (a button's flyout opens upwards by default).
        var menu = new MenuFlyout { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedRight };
        foreach (var (label, cols) in new[] { ("大", 2), ("中", 3), ("小", 4) })
        {
            var item = new ToggleMenuFlyoutItem { Text = label, IsChecked = Cols == cols };
            menu.Opening += (_, _) => item.IsChecked = Cols == cols;
            item.Click += (_, _) => { App.Settings.SetDouble(SettingKeys.ListCols, cols); App.Settings.Save(); Lay(); };
            menu.Items.Add(item);
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var (label, style) in new[] { ("歌单封面", "cover"), ("歌曲堆叠", "albums"), ("歌单 + 歌曲", "mix") })
        {
            var item = new ToggleMenuFlyoutItem { Text = label, IsChecked = CoverStyle == style };
            menu.Opening += (_, _) => item.IsChecked = CoverStyle == style;
            item.Click += (_, _) => { App.Settings.SetString(SettingKeys.ListCover, style); App.Settings.Save(); Lay(); };
            menu.Items.Add(item);
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        var trash = new MenuFlyoutSubItem { Text = "已删除的歌单" };
        menu.Items.Add(trash);
        menu.Opening += (_, _) =>
        {
            trash.Items.Clear();
            foreach (var l in Gs.Store.Trash().Take(30))
            {
                var item = new MenuFlyoutItem { Text = $"{l.Name}（{l.LiveSongs.Count} 首）" };
                var id = l.Id;
                item.Click += (_, _) => Gs.Noted("restore", id, $"恢复「{l.Name}」", () => { Gs.Store.Restore(id); return 0; });
                trash.Items.Add(item);
            }
            trash.IsEnabled = trash.Items.Count > 0;
        };
        var more = new Button { Content = Icons.Make("ellipsis-horizontal", 16), Flyout = menu, CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 6, 10, 6) };
        _undo = new Button { Content = Icons.Make("arrow-undo", 16), CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 6, 10, 6), IsEnabled = false };
        _undo.Click += (_, _) => { if (Gs.TakeBack() is { } step) App.Window?.ShowError("已撤回：" + step.Label); };
        var make = new Button { Content = Icons.Make("add", 16), CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 6, 10, 6) };
        ToolTipService.SetToolTip(make, "新建歌单");
        make.Click += async (_, _) =>
        {
            if (await GsMenu.AskNameAsync("新建歌单", "", "新建") is { } name) App.Window?.Open(GsListPage.Open(Gs.Create(name)));
        };
        var tools = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
        tools.Children.Add(_undo);
        tools.Children.Add(make);
        tools.Children.Add(more);
        header.Children.Add(tools);
        Gs.Changed += () => DispatcherQueue.TryEnqueue(Lay);
        // Made when first shown, after the accounts were read: read their playlists now.
        Loaded += (_, _) => { if (_read) return; _read = true; Reload(); };
        App.AccountsChanged += (_, _) => DispatcherQueue.TryEnqueue(Reload);
        _more = more;
        _column.Children.Add(header);
        _column.Children.Add(_grid);
        Children.Add(new ScrollViewer { Content = _column, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden });
        SizeChanged += (_, e) => { _width = e.NewSize.Width - 48; Lay(); };
    }

    private readonly Button _more;
    private readonly Button _undo;
    private bool _read;

    /// <summary>Smoke: the … menu shown.</summary>
    public void SmokeMenu(bool open)
    {
        if (open) _more.Flyout.ShowAt(_more);
        else _more.Flyout.Hide();
    }

    private static int Cols => (int)(App.Settings.GetDouble(SettingKeys.ListCols) ?? 3);
    private static string CoverStyle => App.Settings.GetString(SettingKeys.ListCover) ?? "cover";

    /// <summary>Reads the accounts' playlists again (sign-in, sign-out, start).</summary>
    public async void Reload()
    {
        Lay();
        await Gs.RefreshAsync();
        Lay();
    }

    private void Lay()
    {
        if (_width <= 0) return;
        _undo.IsEnabled = Gs.Undo.Steps.Count > 0;
        ToolTipService.SetToolTip(_undo, Gs.Undo.Steps.FirstOrDefault() is { } step ? "撤回：" + step.Label : "没有可撤回的操作");
        _grid.Children.Clear();
        _grid.RowDefinitions.Clear();
        _grid.ColumnDefinitions.Clear();
        if (_column.Children.Count > 2) _column.Children.RemoveAt(2);
        var lists = Gs.Ordered();
        if (App.Account is null && App.QqAccount is null && lists.Count == 0)
            _column.Children.Add(new EmptyNote("登录后，你在各平台的歌单会在这里", ("登录网易云音乐", () => App.Window?.Login())));
        // An adaptive grid: as many columns of at least this width as fit.
        var min = Cols switch { 2 => 230.0, 4 => 140.0, _ => 175.0 };
        var n = Math.Max(1, (int)((_width + 18) / (min + 18)));
        var side = Math.Min(300, (_width - 18 * (n - 1)) / n);
        for (var c = 0; c < n; c++) _grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(side) });
        var tiles = lists.Select(l => Tile(l, side)).ToList();
        var heard = App.History.Entries;
        tiles.Add(Plain("播放历史", $"{heard.Count} 首", heard.FirstOrDefault()?.Song.ArtworkUrl ?? "", side, () => App.Window?.Open(ListPages.History())));
        for (var i = 0; i < tiles.Count; i++)
        {
            if (i % n == 0) _grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetRow(tiles[i], i / n);
            Grid.SetColumn(tiles[i], i % n);
            _grid.Children.Add(tiles[i]);
        }
    }

    private static StackPanel Plain(string title, string sub, string art, double side, Action open)
    {
        var s = new StackPanel { Spacing = 4, Background = new SolidColorBrush(Colors.Transparent) };
        s.Children.Add(new Grid { Width = side, Height = side, Children = { new CoverView(art, 14, 400) } });
        var t = Ui.Text(title, 14, null, null, 2);
        t.Height = 38;
        s.Children.Add(t);
        s.Children.Add(Ui.Text(sub, 12, null, Ink.Secondary));
        Ui.Pressable(s, open);
        return s;
    }

    /// <summary>A list: its cover (or its songs' covers stacked), where it comes from, the name on two lines and the count.</summary>
    private static StackPanel Tile(GsPlaylist l, double side)
    {
        var id = l.Id;
        var art = GsMenu.Art(l);
        var s = Plain(l.Name, $"{l.Count} 首", art, side, () => App.Window?.Open(GsListPage.Open(id)));
        var c = (Grid)s.Children[0];
        if (CoverStyle != "cover")
        {
            var arts = l.LiveSongs.Select(x => x.Art).Where(a => a.Length > 0).Distinct().Take(4).ToList();
            var stack = CoverStyle == "albums" ? (arts.Count == 0 ? [art] : arts) : new[] { art }.Concat(arts).Where(a => a.Length > 0).Distinct().Take(3).ToList();
            if (stack.Count >= 2)
            {
                c.Children.Clear();
                c.Children.Add(new StackedCovers(stack, side));
            }
        }
        var mark = Ui.Marks(GsMenu.Marks(l));
        mark.HorizontalAlignment = HorizontalAlignment.Right;
        mark.VerticalAlignment = VerticalAlignment.Bottom;
        mark.Margin = new Thickness(6);
        c.Children.Add(mark);

        var menu = new MenuFlyout();
        void Add(string text, Action act)
        {
            var item = new MenuFlyoutItem { Text = text };
            item.Click += (_, _) => act();
            menu.Items.Add(item);
        }
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            Add("打开", () => App.Window?.Open(GsListPage.Open(id)));
            Add("播放", () => _ = GsMenu.PlayAsync(id));
            Add("随机播放", () => _ = GsMenu.PlayAsync(id, shuffle: true));
            Add("下一首播放", () => _ = GsMenu.PlayAsync(id, next: true));
            menu.Items.Add(new MenuFlyoutSeparator());
            Add("重命名…", () => _ = GsMenu.RenameAsync(id));
            menu.Items.Add(GsMenu.MergeInto(id));
            Add("移到最前", () => Gs.ToFront(id));
            // A NetEase playlist can sit on 首页 as before.
            if (Gs.Store.List(id) is { Sources: [{ Platform: "netease" } src] })
            {
                var p = new Playlist(src.Id, src.Name, src.Art, src.Count, false);
                Add(HomeStore.Pinned(src.Id) ? "取消置顶" : "置顶到首页", () => HomeStore.TogglePin(p));
            }
            menu.Items.Add(new MenuFlyoutSeparator());
            Add("删除…", () => _ = GsMenu.DeleteAsync(id));
        };
        s.ContextFlyout = menu;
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
    private readonly ScrollViewer _scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
    private Border _box = null!;
    private bool _docked;

    /// <summary>Scrolled past its own field: the field goes up into the tab bar (MacTabsBar), and typing carries on there.</summary>
    public event Action<bool>? DockChanged;
    public bool Docked => _docked;
    public string Text => _field.Text;

    public SearchPage()
    {
        _column.Children.Add(Ui.Text("搜索", 30, FontWeights.Bold));
        Ui.Bare(_field);
        var row = new Grid { ColumnSpacing = 8, Padding = new Thickness(12) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.Children.Add(Icons.Make("search", 16, Ink.Secondary));
        Grid.SetColumn(_field, 1);
        row.Children.Add(_field);
        _clear = new Button { Content = Icons.Make("close-circle", 16, Ink.Tertiary), Background = new SolidColorBrush(Colors.Transparent), BorderThickness = new Thickness(0), Padding = new Thickness(4), Visibility = Visibility.Collapsed };
        _clear.Click += (_, _) => _field.Text = "";
        var right = new Grid();
        right.Children.Add(_busy);
        right.Children.Add(_clear);
        Grid.SetColumn(right, 2);
        row.Children.Add(right);
        var field = _box = Glass.Make(row, 26);
        // Comes down from under the tab bar.
        field.Translation = new System.Numerics.Vector3(0, -30, 0);
        field.Opacity = 0;
        field.TranslationTransition = new Vector3Transition { Duration = TimeSpan.FromMilliseconds(380) };
        field.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(300) };
        _column.Children.Add(field);
        _column.Children.Add(Ui.Text("搜索网易云、QQ 音乐、Apple Music 与酷狗的歌曲", 12, null, Ink.Secondary));
        _column.Children.Add(_body);
        _scroll.Content = _column;
        Children.Add(_scroll);
        // Past its own field (the title and the field, 74 down), the field goes up into the tab bar.
        _scroll.ViewChanged += (_, _) =>
        {
            Hide();
            var past = _scroll.VerticalOffset > 74;
            if (past == _docked) return;
            // The keyboard follows the field up into the bar and back down to the page.
            var typing = _field.FocusState != FocusState.Unfocused || _dock?.FocusState is FocusState.Keyboard or FocusState.Pointer or FocusState.Programmatic;
            _docked = past;
            field.OpacityTransition!.Duration = TimeSpan.FromMilliseconds(180);
            field.Opacity = past ? 0 : 1;
            field.IsHitTestVisible = !past;
            DockChanged?.Invoke(past);
            if (typing) DispatcherQueue.TryEnqueue(() =>
            {
                var to = past ? _dock : _field;
                to?.Focus(FocusState.Programmatic);
                if (to is not null) to.SelectionStart = to.Text.Length;
            });
        };
        _field.TextChanged += (_, _) =>
        {
            Typed();
            if (_field.FocusState != FocusState.Unfocused && !Quiet(_field.Text)) Suggest(_field);
            if (_dock is not null && _dock.Text != _field.Text) _dock.Text = _field.Text;
        };
        _field.PreviewKeyDown += (_, e) => Keys(_field, e);
        _field.LostFocus += (_, _) => HideSoon();
        Unloaded += (_, _) => Hide();
        Loaded += (_, _) =>
        {
            field.Translation = System.Numerics.Vector3.Zero;
            field.Opacity = 1;
            DispatcherQueue.TryEnqueue(() => _field.Focus(FocusState.Programmatic));
        };
        ShowIdle();
    }

    public void FocusField()
    {
        if (_docked) _dock?.Focus(FocusState.Keyboard);
        else _field.Focus(FocusState.Keyboard);
    }

    /// <summary>The tab bar's field, while docked: its text is the page's, and its keys work as the page's do.</summary>
    private TextBox? _dock;

    public void Attach(TextBox dock)
    {
        _dock = dock;
        dock.TextChanged += (_, _) =>
        {
            if (!_docked || dock.Text == _field.Text) return;
            _field.Text = dock.Text;
            if (dock.FocusState != FocusState.Unfocused && !Quiet(dock.Text)) Suggest(dock);
        };
        dock.PreviewKeyDown += (_, e) => Keys(dock, e);
        dock.LostFocus += (_, _) => HideSoon();
    }

    // The drop-down under the field (the NetEase client's): whole search words, singers, songs and albums for what is
    // typed so far, with recent searches that loosely match on top. Up and down choose, Enter takes, Esc closes.

    private readonly Popup _suggest = new() { ShouldConstrainToRootBounds = true };
    private readonly StackPanel _rows = new() { Padding = new Thickness(6) };
    private readonly List<(Grid Row, Action Take)> _choices = [];
    private int _chosen = -1;
    private CancellationTokenSource? _suggesting;
    private TextBox? _anchor;

    private async void Suggest(TextBox anchor)
    {
        _suggesting?.Cancel();
        var cts = _suggesting = new CancellationTokenSource();
        var q = anchor.Text.Trim();
        if (q.Length == 0) { Hide(); return; }
        try { await Task.Delay(140, cts.Token); } catch (OperationCanceledException) { return; }
        var recent = History.Where(h => h != q && Loosely(h, q)).Take(3).ToList();
        SearchSuggestions? found = null;
        try { found = await App.Netease.SuggestAsync(q, cts.Token); }
        catch (OperationCanceledException) { return; }
        catch (Exception e) when (e is NcmException or HttpRequestException) { }
        if (cts.IsCancellationRequested || anchor.FocusState == FocusState.Unfocused) return;
        _rows.Children.Clear();
        _choices.Clear();
        _chosen = -1;
        foreach (var h in recent) Row(Icons.Make("time-outline", 15, Ink.Secondary), Marked(h, q, 14, FontWeights.Normal, Ink.Primary, 1), null, () => Take(h));
        if (found is { } f)
        {
            foreach (var w in f.Words.Where(w => !recent.Contains(w)).Take(5)) Row(Icons.Make("search", 15, Ink.Secondary), Marked(w, q, 14, FontWeights.Normal, Ink.Primary, 1), null, () => Take(w));
            foreach (var a in f.Artists.Take(2))
            {
                var face = new CoverView(a.Avatar, 13, 100) { Width = 26, Height = 26 };
                var who = a;
                Row(face, Marked(a.Name, q, 14, FontWeights.SemiBold, Ink.Primary, 1), "歌手", () =>
                {
                    Remember(who.Name);
                    Hide();
                    App.Window?.Open(ArtistPages.Artist(who.Id, who.Name));
                });
            }
            foreach (var x in f.Songs.Take(4))
            {
                var song = x;
                Row(Icons.Make("musical-note", 15, Ink.Secondary), Marked(x.Artist.Length > 0 ? $"{x.Title} - {x.Artist}" : x.Title, q, 14, FontWeights.Normal, Ink.Primary, 1), "单曲", async () =>
                {
                    Remember(song.Title);
                    Hide();
                    try { if (await App.Netease.SongAsync(song.Id) is { } whole) Play(whole); }
                    catch (Exception e) when (e is NcmException or HttpRequestException) { }
                });
            }
            foreach (var x in f.Albums.Take(2))
            {
                var album = x;
                Row(Icons.Make("list-outline", 15, Ink.Secondary), Marked(x.Artist.Length > 0 ? $"{x.Name} - {x.Artist}" : x.Name, q, 14, FontWeights.Normal, Ink.Primary, 1), "专辑", () =>
                {
                    Remember(album.Name);
                    Hide();
                    App.Window?.Open(ArtistPages.Album(album.Id, album.Name, ""));
                });
            }
        }
        if (_choices.Count == 0) { Hide(); return; }
        Open(anchor);
    }

    /// <summary>Every character of <paramref name="q"/> in <paramref name="text"/>, in order (spaces and case aside).</summary>
    private static bool Loosely(string text, string q)
    {
        var t = Charts.Norm(text);
        var k = Charts.Norm(q);
        if (k.Length == 0) return false;
        if (t.Contains(k, StringComparison.Ordinal)) return true;
        var i = 0;
        foreach (var c in t) if (i < k.Length && c == k[i]) i++;
        return i == k.Length;
    }

    private void Row(FrameworkElement mark, TextBlock words, string? kind, Action take)
    {
        var row = new Grid { Padding = new Thickness(10, 7, 10, 7), ColumnSpacing = 10, CornerRadius = new CornerRadius(10), Background = new SolidColorBrush(Colors.Transparent) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(26) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        mark.HorizontalAlignment = HorizontalAlignment.Center;
        mark.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(mark);
        words.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(words, 1);
        row.Children.Add(words);
        if (kind is not null)
        {
            var tag = Ui.Text(kind, 11, null, Ink.Tertiary);
            tag.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(tag, 2);
            row.Children.Add(tag);
        }
        var at = _choices.Count;
        row.PointerEntered += (_, _) => Choose(at);
        row.PointerExited += (_, _) => { if (_chosen == at) Choose(-1); };
        row.Tapped += (_, e) => { e.Handled = true; take(); };
        _rows.Children.Add(row);
        _choices.Add((row, take));
    }

    private void Choose(int i)
    {
        _chosen = i;
        for (var k = 0; k < _choices.Count; k++) _choices[k].Row.Background = k == i ? Ink.Fill(12) : new SolidColorBrush(Colors.Transparent);
    }

    private void Open(TextBox anchor)
    {
        _anchor = anchor;
        // Under the field: the page's glass box, or the tab bar's field.
        FrameworkElement under = _docked ? anchor : _box;
        if (XamlRoot is null || under.XamlRoot is null) return;
        var at = under.TransformToVisual(null).TransformPoint(new global::Windows.Foundation.Point(0, under.ActualHeight + 8));
        var width = Math.Max(320, under.ActualWidth + (_docked ? 60 : 0));
        if (_suggest.Child is null)
        {
            var card = Glass.Make(_rows, 18);
            _suggest.Child = card;
        }
        ((FrameworkElement)_suggest.Child).Width = width;
        _suggest.XamlRoot = XamlRoot;
        _suggest.HorizontalOffset = _docked ? at.X - 30 : at.X;
        _suggest.VerticalOffset = at.Y;
        _suggest.IsOpen = true;
    }

    private void Hide()
    {
        _suggesting?.Cancel();
        _suggest.IsOpen = false;
        _chosen = -1;
    }

    private void HideSoon() => DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, async () =>
    {
        await Task.Delay(180);
        if (_anchor?.FocusState is null or FocusState.Unfocused) Hide();
    });

    private void Keys(TextBox field, Microsoft.UI.Xaml.Input.KeyRoutedEventArgs e)
    {
        var open = _suggest.IsOpen && _choices.Count > 0;
        switch (e.Key)
        {
            case global::Windows.System.VirtualKey.Down when open:
                Choose((_chosen + 1) % _choices.Count);
                e.Handled = true;
                break;
            case global::Windows.System.VirtualKey.Up when open:
                Choose(_chosen <= 0 ? _choices.Count - 1 : _chosen - 1);
                e.Handled = true;
                break;
            case global::Windows.System.VirtualKey.Escape:
                // Also one still on its way: it must not open after Esc.
                Hide();
                e.Handled = open;
                break;
            case global::Windows.System.VirtualKey.Enter:
                if (open && _chosen >= 0) _choices[_chosen].Take();
                else { Hide(); Remember(); }
                e.Handled = true;
                break;
        }
    }

    /// <summary>A whole word from the drop-down: it becomes the search.</summary>
    // What was picked is searched, not suggested on again (TextChanged comes after the text is set, so by its text).
    private string? _taken;

    private bool Quiet(string text)
    {
        if (_taken is null) return false;
        var same = text == _taken;
        if (same || _field.Text != _taken) _taken = null;
        return same;
    }

    private void Take(string word)
    {
        Hide();
        _taken = word;
        _field.Text = word;
        Remember();
    }

    public void Query(string text)
    {
        _field.Text = text;
        Remember();
    }

    private static List<string> History =>
        (App.Settings.GetString(SettingKeys.SearchHistory) ?? "").Split('\n', StringSplitOptions.RemoveEmptyEntries).ToList();

    private void Remember() => Remember(_field.Text);

    private static void Remember(string text)
    {
        var q = text.Trim();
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
            // Every platform at once (MacSearchPage.search); one that fails gives nothing and the others still show.
            var people = SingerAsync(q, cts.Token);
            NcmException? failed = null;
            async Task<IReadOnlyList<Song>> Quietly(Func<Task<IReadOnlyList<Song>>> find)
            {
                try { return await find(); }
                catch (NcmException e) { failed ??= e; return []; }
                catch (HttpRequestException) { return []; }
            }
            var netease = Quietly(() => App.Netease.SearchAsync(q, cts.Token));
            var qq = Quietly(() => App.Qq.SearchAsync(q, cts.Token));
            var apple = Quietly(() => MoreSearch.AppleAsync(q, cts.Token));
            var kugou = Quietly(() => MoreSearch.KugouAsync(q, cts.Token));
            var lists = new (string, IReadOnlyList<Song>)[]
            {
                ("netease", await netease), ("qq", await qq), ("apple", await apple), ("kugou", await kugou),
            };
            var singers = await people;
            if (cts.IsCancellationRequested) return;
            var signedIn = new HashSet<string>();
            if (App.Netease.Client.LoggedIn) signedIn.Add("netease");
            if (App.Qq.LoggedIn) signedIn.Add("qq");
            var rows = MoreSearch.Merge(lists, signedIn, q);
            var who = Singer(q, singers, rows);
            if (rows.Count == 0 && failed is not null)
            {
                _body.Children.Clear();
                _body.Children.Add(new EmptyNote(failed.Message));
                return;
            }
            ShowResults(q, rows, who);
        }
        catch (OperationCanceledException) { }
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

    /// <summary>The singers the query may name (MacSearchPage.search): the name or an alias exactly, or a name of two or
    /// more characters inside the query ("周杰伦 晴天").</summary>
    private static async Task<IReadOnlyList<ArtistInfo>> SingerAsync(string q, CancellationToken ct)
    {
        try
        {
            var people = await App.Netease.SearchArtistsAsync(q, 3, ct);
            var k = Charts.Norm(q);
            return people.Where(a =>
            {
                var n = Charts.Norm(a.Name);
                return n == k || a.Alias.Any(x => Charts.Norm(x) == k) || (n.Length >= 2 && k.Contains(n, StringComparison.Ordinal));
            }).ToList();
        }
        catch (Exception e) when (e is NcmException or HttpRequestException) { return []; }
    }

    /// <summary>The singer card. When the query is the leading song's title (一路向北, 稻香), a singer named or nicknamed
    /// after it (星小北, whose alias is 一路向北) shows only if their songs are among the first ten.</summary>
    private static ArtistInfo? Singer(string q, IReadOnlyList<ArtistInfo> singers, IReadOnlyList<MoreSearch.Row> rows)
    {
        var titled = rows.Count > 0 && Charts.Norm(Charts.CoreTitle(rows[0].Song.Title)) == Charts.Norm(q);
        return singers.FirstOrDefault(a => !titled || rows.Take(10).Any(r => BiliMatch.SameArtist(r.Song.Artist, a.Name)));
    }

    private void ShowResults(string q, IReadOnlyList<MoreSearch.Row> rows, ArtistInfo? who)
    {
        _body.Children.Clear();
        if (rows.Count == 0) { _body.Children.Add(new EmptyNote($"没有找到「{q}」")); return; }
        if (who is not null) _body.Children.Add(Who(who));
        _body.Children.Add(Best(rows[0], q));
        var rest = rows.Skip(1).ToList();
        if (rest.Count > 0)
        {
            var marks = new Dictionary<string, string[]>();
            foreach (var r in rest) marks.TryAdd(r.Song.Id, r.Platforms);
            _body.Children.Add(new SongTable(rest.Select(r => r.Song).ToList(), playOne: Play) { Marks = marks });
        }
    }

    /// <summary>The singer this search is, above the songs; it opens their page.</summary>
    private Grid Who(ArtistInfo a)
    {
        var g = new Grid { Padding = new Thickness(12), ColumnSpacing = 14, CornerRadius = new CornerRadius(22), Background = Ink.Fill(6) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.Children.Add(new CoverView(a.Avatar, 28, 200) { Width = 56, Height = 56 });
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(Ui.Text("歌手", 12, null, Ink.Secondary));
        words.Children.Add(Ui.Text(a.Name, 18, FontWeights.Bold));
        words.Children.Add(Ui.Text($"{a.SongCount} 首歌曲 · {a.AlbumCount} 张专辑", 12, null, Ink.Secondary));
        Grid.SetColumn(words, 1);
        g.Children.Add(words);
        var go = Icons.Make("chevron-forward", 14, Ink.Secondary);
        go.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(go, 2);
        g.Children.Add(go);
        Ui.Pressable(g, () =>
        {
            Remember();
            App.Window?.Open(ArtistPages.Artist(a.Id, a.Name));
        });
        return g;
    }

    /// <summary>最佳匹配: the first result, large, with a round play button.</summary>
    private Grid Best(MoreSearch.Row row, string q)
    {
        var s = row.Song;
        var g = new Grid { Padding = new Thickness(12), ColumnSpacing = 14, CornerRadius = new CornerRadius(22), Background = Ink.Fill(6) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var c = new CoverView(s.ArtworkUrl, 14, 240) { Width = 84, Height = 84 };
        g.Children.Add(c);
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        var label = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        label.Children.Add(Ui.Text("最佳匹配", 12, null, Ink.Secondary));
        label.Children.Add(Ui.Marks(row.Platforms));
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
            var all = new TextLink("全部清除", new SolidColorBrush(Color.FromArgb(255, 255, 59, 48)), async () =>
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
            });
            buttons.Children.Add(all);
        }
        var edit = new TextLink(_editing ? "完成" : "编辑", Ink.Accent, () => { _editing = !_editing; ShowIdle(); }, 14, FontWeights.SemiBold);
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
            var chip = Glass.Round(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Padding = new Thickness(14, 8, 14, 8), Background = Ink.Fill(7) }, 17);
            var label = Ui.Text(h, 14);
            label.MaxWidth = 240;
            chip.Children.Add(label);
            if (_editing) chip.Children.Add(Icons.Make("close-circle", 14, Ink.Tertiary));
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
        _form.Children.Add(Accounts());
        _form.Children.Add(PlaylistSync());

        var history = Form.Row("播放历史", Ui.Text($"{App.History.Entries.Count} 首", 13, null, Ink.Secondary));
        history.Background = new SolidColorBrush(Colors.Transparent);
        Ui.Pressable(history, () => App.Window?.Open(ListPages.History()));
        var import = Form.Row("导入歌单", Ui.Text(ImportPage.Lists.Count > 0 ? $"{ImportPage.Lists.Count} 个" : "链接、文本或文件", 13, null, Ink.Secondary));
        import.Background = new SolidColorBrush(Colors.Transparent);
        Ui.Pressable(import, () => App.Window?.Open(ImportPage.Open()));
        _form.Children.Add(Form.Section(null, [history, import]));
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
        if (Fonts.Have)
            _form.Children.Add(Form.Section("致谢", [Form.Row("界面字体", Ui.Text("MiSans · 小米", 13, null, Ink.Secondary))]));
    }

    /// <summary>歌单同步 (PlatformSyncPage): how far changes here go back to each platform's own playlists.</summary>
    private static StackPanel PlaylistSync()
    {
        UIElement Level(string platform)
        {
            var pick = new Segmented(["只读", "同步歌曲", "完全同步"], Gs.Sync.Level(platform), i => Gs.Sync.SetLevel(platform, i));
            var note = platform == "qq"
                ? "同步歌曲：加歌、删歌、合并跟到 QQ 音乐的自建歌单；完全同步：还允许删除平台歌单、平台删掉的歌这里也删（QQ 暂不支持改名）"
                : "同步歌曲：加歌、删歌、合并跟到网易云的自建歌单；完全同步：还跟随改名、允许删除平台歌单、平台删掉的歌这里也删";
            return Form.Row(PlatformSync.Name(platform), pick, note);
        }
        var undo = new Segmented(["1", "2", "3", "4", "5"], Gs.Undo.Limit - 1, i =>
        {
            Gs.Undo.Limit = i + 1;
            App.Settings.SetDouble("gs.undo", i + 1);
            App.Settings.Save();
        });
        return Form.Section("歌单同步", [Level("netease"), Level("qq"), Form.Row("可撤回步数", undo)],
            "所有平台的歌单都会出现在「歌单」里，可以合并、改名、删除。默认只读：这里的修改不会动平台上的歌单。删除平台歌单每次都会单独确认，「我喜欢」不会被改名或删除。");
    }

    /// <summary>账号 (AccountsPage): QQ 音乐 and 哔哩哔哩 beside NetEase, and whether Bilibili may fill in for songs none of
    /// the platforms plays.</summary>
    private static StackPanel Accounts()
    {
        UIElement Row(string platform, string label, string? name, string? face)
        {
            var row = new Grid { Padding = new Thickness(10, 8, 10, 8), ColumnSpacing = 14 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(new CoverView(face ?? "", 18, 120) { Width = 36, Height = 36 });
            var who = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
            who.Children.Add(Ui.Text(name ?? "未登录", 14, FontWeights.SemiBold));
            who.Children.Add(Ui.Text(label, 12, null, Ink.Secondary));
            Grid.SetColumn(who, 1);
            row.Children.Add(who);
            var act = name is null
                ? new Button { Content = "登录" }
                : new Button { Content = "退出", Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 59, 48)) };
            act.VerticalAlignment = VerticalAlignment.Center;
            act.Click += (_, _) => { if (name is null) App.Window?.LoginOther(platform); else App.Window?.LogoutOther(platform); };
            Grid.SetColumn(act, 2);
            row.Children.Add(act);
            return row;
        }
        var bili = App.BiliAccount;
        var fill = Form.Row("补全音源", Form.Switch(App.Settings.GetBool(SettingKeys.BiliFallback, false), on =>
        {
            App.Settings.SetBool(SettingKeys.BiliFallback, on);
            App.Settings.Save();
            App.Playback.BiliFallback = on;
        }));
        return Form.Section("其他平台", [
            Row("qq", "QQ 音乐", App.QqAccount?.Nickname, App.QqAccount?.AvatarUrl),
            Row("bili", "哔哩哔哩", bili is null ? null : bili.Name + (bili.Vip ? " · 大会员" : ""), bili?.Face),
            fill,
        ], "登录 QQ 音乐后，网易云放不了或只有试听的歌会从 QQ 音乐播放。补全音源：两个平台都放不了时，从哔哩哔哩找同一首（歌手必须对得上，拿不准就不放）；不登录也能用，登录后音质更高。");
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
        // 漫游风格, 私人 DJ and its voice (MacSettingsSections 播放).
        var modes = RoamMode.Netease;
        var roam = new ComboBox { MinWidth = 120 };
        foreach (var m in modes) roam.Items.Add(m.Label);
        roam.SelectedIndex = Math.Max(0, Array.FindIndex(modes, m => m.Id == Roaming.Mode.Id));
        roam.SelectionChanged += (_, _) => { if (roam.SelectedIndex >= 0) Roaming.Mode = modes[roam.SelectedIndex]; };
        var voices = new ComboBox { MinWidth = 120 };
        var voiceRow = Form.Row("DJ 音色", voices, "只在默认风格下插播");
        async void FillVoices()
        {
            voiceRow.Visibility = Visibility.Collapsed;
            if (!Roaming.DjOn) return;
            await Roaming.LoadVoicesAsync();
            if (!Roaming.DjOn || Roaming.Voices.Count == 0) return;
            voices.Items.Clear();
            foreach (var v in Roaming.Voices) voices.Items.Add(v.Name);
            var list = Roaming.Voices.ToList();
            voices.SelectedIndex = Math.Max(0, list.FindIndex(v => v.Id == Roaming.Voice));
            voiceRow.Visibility = Visibility.Visible;
            Motion.FadeIn(voiceRow, 200);
        }
        voices.SelectionChanged += (_, _) =>
        {
            if (voices.SelectedIndex >= 0 && voices.SelectedIndex < Roaming.Voices.Count) Roaming.Voice = Roaming.Voices[voices.SelectedIndex].Id;
        };
        var dj = Form.Switch(Roaming.DjOn, on => { Roaming.DjOn = on; FillVoices(); });
        FillVoices();
        return Form.Section("播放",
        [
            Form.Row("音质", box), Form.Row("漫游风格", roam),
            Form.Row("私人 DJ", dj, "私人漫游时，在歌曲之间插播 DJ 串场语音"), voiceRow,
            Form.Row("跟随其他播放器", Form.Switch(App.Settings.GetBool(SettingKeys.FollowExternal, true), on =>
            {
                App.Settings.SetBool(SettingKeys.FollowExternal, on);
                App.Settings.Save();
                App.Playback.FollowExternal = on;
            }), "电脑上的网易云音乐、QQ 音乐开始播放时，这里暂停自己的歌，显示它的歌词与进度，播放键也控制它"),
        ], "网易云按会员等级和版权给出实际音质；播放页显示实际拿到的音质，也可以在那里直接切换。");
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
