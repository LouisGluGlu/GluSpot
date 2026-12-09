using GluSpot.Core.Net;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using FontWeight = global::Windows.UI.Text.FontWeight;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using VirtualKey = global::Windows.System.VirtualKey;

namespace GluSpot.App;

/// <summary>Songs as rows (MacSongTable): hover lights a row, a click chooses it, double-click or Return plays from it,
/// the arrow keys move the choice, right-click has the rest.</summary>
public sealed partial class SongTable : UserControl
{
    public sealed record Item(int Index, Song Song);

    private readonly ItemsRepeater _rows = new() { Layout = new StackLayout { Spacing = 0 } };
    private readonly HashSet<SongRow> _live = [];
    private readonly DispatcherQueue _ui = DispatcherQueue.GetForCurrentThread();
    internal IReadOnlyList<Song> Songs { get; }
    internal bool Compact { get; }
    internal Action<Song>? PlayOne { get; }
    /// <summary>The GluSpot list these songs are in: the menu can take a song out of it.</summary>
    public string? ListId { get; init; }
    /// <summary>After a song was taken out of <see cref="ListId"/>.</summary>
    public Action? Removed { get; init; }
    internal int Chosen { get; private set; } = -1;
    internal SongRow? Hovered { get; set; }

    /// <summary>The platforms each song was found on (search), shown after its title.</summary>
    public IReadOnlyDictionary<string, string[]>? Marks { get; init; }

    /// <param name="playOne">Instead of playing the list from a song (search plays only that song, right after the current one).</param>
    public SongTable(IReadOnlyList<Song> songs, bool compact = false, Action<Song>? playOne = null)
    {
        Songs = songs;
        Compact = compact;
        PlayOne = playOne;
        IsTabStop = true;
        UseSystemFocusVisuals = false;
        _rows.ItemsSource = songs.Select((s, i) => new Item(i, s)).ToList();
        _rows.ItemTemplate = new RowFactory(this);
        Content = _rows;
        KeyDown += OnKey;
        EventHandler changed = (_, _) => _ui.TryEnqueue(RefreshAll);
        Loaded += (_, _) => { App.Playback.StateChanged += changed; App.LikedChanged += changed; };
        Unloaded += (_, _) => { App.Playback.StateChanged -= changed; App.LikedChanged -= changed; };
    }

    internal void Track(SongRow row, bool live)
    {
        if (live) _live.Add(row); else _live.Remove(row);
    }

    internal void Choose(int i)
    {
        Chosen = i;
        Focus(FocusState.Pointer);
        RefreshAll();
    }

    internal void RefreshAll()
    {
        foreach (var r in _live) r.Paint();
    }

    internal void Start(int i)
    {
        if (i < 0 || i >= Songs.Count) return;
        if (PlayOne is { } one) one(Songs[i]);
        else _ = App.Playback.PlayAsync(Songs, i);
    }

    private void OnKey(object sender, KeyRoutedEventArgs e)
    {
        switch (e.Key)
        {
            case VirtualKey.Enter when Chosen >= 0:
                Start(Chosen);
                break;
            case VirtualKey.Down:
                Chosen = Math.Min(Songs.Count - 1, Chosen + 1);
                RefreshAll();
                break;
            case VirtualKey.Up:
                Chosen = Math.Max(0, Chosen < 0 ? 0 : Chosen - 1);
                RefreshAll();
                break;
            default:
                return;
        }
        e.Handled = true;
    }

    /// <summary>The right-click menu: play, play next, the artist, like.</summary>
    internal void Menu(SongRow row, Song s, int i, FrameworkElement at, global::Windows.Foundation.Point where)
    {
        var menu = new MenuFlyout();
        void Add(string text, Action act, bool enabled = true)
        {
            var item = new MenuFlyoutItem { Text = text, IsEnabled = enabled };
            item.Click += (_, _) => act();
            menu.Items.Add(item);
        }
        Add("播放", () => Start(i));
        Add("下一首播放", () => _ = App.Playback.PlayNextAsync(s));
        var who = s.Artist.Split(" / ")[0].Trim();
        if (who.Length > 0) Add($"歌手：{who}", () => ArtistPages.OpenArtist(s));
        if (s.AlbumId.Length > 0 && s.AlbumId != "0" && s.Album.Length > 0) Add($"专辑：{s.Album}", () => App.Window?.Open(ArtistPages.Album(s.AlbumId, s.Album, s.ArtworkUrl)));
        menu.Items.Add(new MenuFlyoutSeparator());
        menu.Items.Add(GsMenu.AddTo(() => new[] { s }));
        if (ListId is { } list)
            Add("从歌单中删除", () => { Gs.Remove(new[] { s }, list); Removed?.Invoke(); });
        var liked = App.Liked.Contains(s.Id);
        Add(liked ? "取消喜欢" : "喜欢", () => _ = App.ToggleLikeAsync(s), App.Account is not null);
        Add("复制歌名", () =>
        {
            var data = new global::Windows.ApplicationModel.DataTransfer.DataPackage();
            data.SetText($"{s.Title} - {s.Artist}");
            global::Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(data);
        });
        menu.ShowAt(at, where);
    }

    private sealed partial class RowFactory(SongTable table) : IElementFactory
    {
        private readonly Stack<SongRow> _pool = new();

        public UIElement GetElement(ElementFactoryGetArgs args)
        {
            var row = _pool.Count > 0 ? _pool.Pop() : new SongRow(table);
            if (args.Data is Item item) row.Bind(item.Index, item.Song);
            table.Track(row, true);
            return row;
        }

        public void RecycleElement(ElementFactoryRecycleArgs args)
        {
            if (args.Element is not SongRow row) return;
            table.Track(row, false);
            _pool.Push(row);
        }
    }
}

/// <summary>One song: number (play on hover, a speaker while it plays), cover, title and artist, album, liked, length.</summary>
public sealed partial class SongRow : Grid
{
    private readonly SongTable _table;
    private readonly TextBlock _number = Ui.Text("", 13, null, Ink.Secondary);
    private readonly IconView _speaker = new("volume-high", 13, Ink.Accent) { Visibility = Visibility.Collapsed };
    private readonly Grid _playHit = new() { Background = new SolidColorBrush(Colors.Transparent), Visibility = Visibility.Collapsed };
    private readonly CoverView _cover = new(5, 100) { Width = 36, Height = 36 };
    private readonly TextBlock _title = Ui.Text("", 13);
    private readonly ContentControl _marks = new() { VerticalAlignment = VerticalAlignment.Center, IsTabStop = false };
    private readonly TextBlock _artist = Ui.Text("", 11, null, Ink.Secondary);
    private readonly TextBlock _album = Ui.Text("", 12, null, Ink.Secondary);
    private readonly IconView _heart = new("heart", 11, new SolidColorBrush(global::Windows.UI.Color.FromArgb(255, 255, 45, 85)));
    private readonly TextBlock _length = Ui.Text("", 12, null, Ink.Secondary);
    private int _index;
    private Song? _song;

    public SongRow(SongTable table)
    {
        _table = table;
        Padding = new Thickness(10, 6, 10, 6);
        CornerRadius = new CornerRadius(8);
        ColumnSpacing = 12;
        Background = new SolidColorBrush(Colors.Transparent);
        foreach (var w in new[] { new GridLength(28), new GridLength(36), new GridLength(1, GridUnitType.Star),
                     table.Compact ? new GridLength(0) : new GridLength(1, GridUnitType.Star), GridLength.Auto, new GridLength(48) })
            ColumnDefinitions.Add(new ColumnDefinition { Width = w });

        var lead = new Grid();
        _number.HorizontalAlignment = HorizontalAlignment.Center;
        _number.VerticalAlignment = VerticalAlignment.Center;
        _speaker.HorizontalAlignment = HorizontalAlignment.Center;
        var play = Ui.Glyph(IslandGlyphs.Kind.Play, 12, Ink.Primary);
        play.HorizontalAlignment = HorizontalAlignment.Center;
        play.VerticalAlignment = VerticalAlignment.Center;
        _playHit.Children.Add(play);
        _playHit.Tapped += (_, e) => { e.Handled = true; _table.Start(_index); };
        lead.Children.Add(_number);
        lead.Children.Add(_speaker);
        lead.Children.Add(_playHit);
        Children.Add(lead);

        _cover.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_cover, 1);
        Children.Add(_cover);
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(_title);
        words.Children.Add(_artist);
        Grid.SetColumn(words, 2);
        Children.Add(words);
        _album.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_album, 3);
        if (!table.Compact) Children.Add(_album);
        // The platforms the song was found on, then the heart (MacSongTable).
        _heart.VerticalAlignment = VerticalAlignment.Center;
        var tail = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        tail.Children.Add(_marks);
        tail.Children.Add(_heart);
        Grid.SetColumn(tail, 4);
        Children.Add(tail);
        _length.HorizontalAlignment = HorizontalAlignment.Right;
        _length.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_length, 5);
        Children.Add(_length);

        // The hover light fades in and out rather than switching (the Mac's .easeOut(0.15)).
        BackgroundTransition = new BrushTransition { Duration = TimeSpan.FromMilliseconds(130) };
        PointerEntered += (_, _) => { _table.Hovered = this; Paint(); };
        PointerExited += (_, _) => { if (_table.Hovered == this) _table.Hovered = null; Paint(); };
        Tapped += (_, _) => _table.Choose(_index);
        DoubleTapped += (_, _) => { _table.Choose(_index); _table.Start(_index); };
        RightTapped += (_, e) =>
        {
            if (_song is null) return;
            e.Handled = true;
            _table.Menu(this, _song, _index, this, e.GetPosition(this));
        };
    }

    public void Bind(int index, Song song)
    {
        _index = index;
        _song = song;
        _number.Text = (index + 1).ToString(System.Globalization.CultureInfo.InvariantCulture);
        _cover.Url = song.ArtworkUrl;
        _title.Text = song.Title;
        _marks.Content = _table.Marks?.TryGetValue(song.Id, out var marks) == true ? Ui.Marks(marks) : null;
        _artist.Text = song.Artist;
        _album.Text = song.Album;
        _length.Text = Format.Duration(song.DurationMs);
        Paint();
    }

    public void Paint()
    {
        if (_song is null) return;
        var on = App.Playback.Current?.Id == _song.Id;
        var hover = _table.Hovered == this;
        _playHit.Visibility = hover ? Visibility.Visible : Visibility.Collapsed;
        _speaker.Visibility = !hover && on ? Visibility.Visible : Visibility.Collapsed;
        _speaker.Symbol = App.Playback.IsPlaying ? "volume-high" : "pause";
        _number.Visibility = !hover && !on ? Visibility.Visible : Visibility.Collapsed;
        _title.Foreground = on ? Ink.Accent : Ink.Primary;
        _heart.Visibility = App.Liked.Contains(_song.Id) ? Visibility.Visible : Visibility.Collapsed;
        Background = _table.Chosen == _index ? Ink.Fill(13) : hover ? Ink.Fill(7) : new SolidColorBrush(Colors.Transparent);
    }
}
