using GluSpot.Core.Library;
using GluSpot.Core.Net;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace GluSpot.App;

/// <summary>The charts (the phone's ChartsPage): 歌曲榜 merges NetEase, QQ and 酷狗's list of the same name, 歌手榜
/// their singer lists; sorted 综合 (each list's (N+1−rank)/N summed) or by one platform's own order. A QQ or 酷狗
/// song plays from its NetEase copy, found when it comes up.</summary>
public static class ChartsPage
{
    public static Route Songs() => new("charts", pane => Build(pane, false));
    public static Route Artists() => new("charts:artists", pane => Build(pane, true));

    private static readonly string[] Sorts = ["综合", "网易云", "QQ", "酷狗"];

    private static FrameworkElement Build(Pane pane, bool artists)
    {
        var page = new ListScaffold(pane);
        var col = page.Column;
        var head = new StackPanel { Spacing = 2, Margin = new Thickness(4, 8, 0, 0) };
        head.Children.Add(Ui.Text("排行榜", 34, FontWeights.Black));
        head.Children.Add(Ui.Text("网易云 · QQ 音乐 · 酷狗 综合排名", 13, null, Ink.Secondary));
        col.Children.Add(head);

        var chart = "hot";
        var region = 1;
        var sort = 0;
        var pickers = new StackPanel { Spacing = 10 };
        col.Children.Add(pickers);
        var body = new StackPanel { Spacing = 4 };
        col.Children.Add(body);

        List<ChartSong> songs = [];
        List<MergedArtist> singers = [];
        var cts = new CancellationTokenSource();
        page.Unloaded += (_, _) => cts.Cancel();
        col.Children.Insert(col.Children.IndexOf(head) + 1, new Segmented(["歌曲榜", "歌手榜"], artists ? 1 : 0, i => { artists = i == 1; Pickers(); _ = Load(); }));

        void Pickers()
        {
            pickers.Children.Clear();
            if (artists)
                pickers.Children.Add(new Segmented([.. Charts.Regions], region - 1, i => { region = i + 1; _ = Load(); }));
            else
                pickers.Children.Add(new Segmented([.. Charts.Songs.Select(d => d.Label)], Charts.Songs.ToList().FindIndex(d => d.Id == chart),
                    i => { chart = Charts.Songs[i].Id; _ = Load(); }));
            pickers.Children.Add(new Segmented(Sorts, sort, i => { sort = i; Show(); }));
        }

        async Task Load()
        {
            cts.Cancel();
            cts = new CancellationTokenSource();
            var ct = cts.Token;
            body.Children.Clear();
            body.Children.Add(new SkeletonRows(10));
            try
            {
                if (artists)
                {
                    var r = region;
                    var lists = await Task.WhenAll(
                        Safe("netease", () => App.Netease.ArtistChartAsync(r, ct)),
                        Safe("qq", () => ChartSources.QqSingersAsync(r, ct)),
                        Safe("kugou", () => ChartSources.KugouSingersAsync(r, ct)));
                    if (ct.IsCancellationRequested) return;
                    singers = Charts.Merge(lists);
                }
                else
                {
                    var d = Charts.Of(chart);
                    var lists = await Task.WhenAll(
                        Safe("netease", () => d.Netease is { } n ? App.Netease.PlaylistTracksAsync(n.ToString(System.Globalization.CultureInfo.InvariantCulture), ct) : None<Song>()),
                        Safe("qq", () => d.Qq is { } q ? ChartSources.QqTopAsync(q, ct) : None<Song>()),
                        Safe("kugou", () => d.Kugou is { } k ? ChartSources.KugouTopAsync(k, ct) : None<Song>()));
                    if (ct.IsCancellationRequested) return;
                    songs = Charts.Merge(lists);
                    page.Stream(ListScaffold.Arts(songs.Select(s => s.Song)));
                }
                Show();
            }
            catch (OperationCanceledException) { }
        }

        void Show()
        {
            body.Children.Clear();
            var platform = sort == 0 ? null : Charts.Order[sort - 1];
            if (artists)
            {
                var list = Sorted(singers, a => a.Ranks, platform);
                if (list.Count == 0) { body.Children.Add(new EmptyNote("暂时取不到歌手榜")); return; }
                var grid = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal, ItemWidth = 132, ItemHeight = 178 };
                for (var i = 0; i < list.Count; i++) grid.Children.Add(Singer(list[i], i + 1));
                body.Children.Add(grid);
            }
            else
            {
                var list = Sorted(songs, s => s.Ranks, platform);
                if (list.Count == 0) { body.Children.Add(new EmptyNote("暂时取不到这个榜单")); return; }
                var queue = list.Select(s => s.Song).ToList();
                var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Margin = new Thickness(0, 0, 0, 8) };
                keys.Children.Add(Ui.Bordered("play", "播放全部", () => _ = App.Playback.PlayAsync(queue, 0), true));
                keys.Children.Add(Ui.Bordered("shuffle", "随机播放", () => _ = App.Playback.PlayAsync(queue.OrderBy(_ => Random.Shared.Next()).ToList(), 0)));
                body.Children.Add(keys);
                for (var i = 0; i < list.Count; i++) body.Children.Add(Row(list[i], i + 1, queue, i));
            }
            Motion.FadeIn(body, 200);
        }

        Pickers();
        page.Loaded += (_, _) =>
        {
            if (body.Tag is not null) return;
            body.Tag = true;
            _ = Load();
        };
        return page;
    }

    private static Task<List<ChartSong>>? _topSongs;
    private static Task<List<MergedArtist>>? _topArtists;

    /// <summary>The default song chart (热歌, 综合), loaded once for the home page's card; a failed load is tried again next time.</summary>
    public static Task<List<ChartSong>> TopSongsAsync()
    {
        if (_topSongs is { IsFaulted: false, IsCanceled: false } t && !(t.IsCompleted && t.Result.Count == 0)) return t;
        return _topSongs = Load();
        static async Task<List<ChartSong>> Load()
        {
            var d = Charts.Of("hot");
            var lists = await Task.WhenAll(
                Safe("netease", () => d.Netease is { } n ? App.Netease.PlaylistTracksAsync(n.ToString(System.Globalization.CultureInfo.InvariantCulture), CancellationToken.None) : None<Song>()),
                Safe("qq", () => d.Qq is { } q ? ChartSources.QqTopAsync(q, CancellationToken.None) : None<Song>()),
                Safe("kugou", () => d.Kugou is { } k ? ChartSources.KugouTopAsync(k, CancellationToken.None) : None<Song>()));
            return Charts.Merge(lists);
        }
    }

    /// <summary>The default singer chart (华语, 综合), for the home page's card.</summary>
    public static Task<List<MergedArtist>> TopArtistsAsync()
    {
        if (_topArtists is { IsFaulted: false, IsCanceled: false } t && !(t.IsCompleted && t.Result.Count == 0)) return t;
        return _topArtists = Load();
        static async Task<List<MergedArtist>> Load()
        {
            var lists = await Task.WhenAll(
                Safe("netease", () => App.Netease.ArtistChartAsync(1, CancellationToken.None)),
                Safe("qq", () => ChartSources.QqSingersAsync(1, CancellationToken.None)),
                Safe("kugou", () => ChartSources.KugouSingersAsync(1, CancellationToken.None)));
            return Charts.Merge(lists);
        }
    }

    private static Task<IReadOnlyList<T>> None<T>() => Task.FromResult<IReadOnlyList<T>>([]);

    /// <summary>One platform's list; a platform that fails leaves its part out rather than failing the chart.</summary>
    private static async Task<(string, IReadOnlyList<T>)> Safe<T>(string name, Func<Task<IReadOnlyList<T>>> load)
    {
        try { return (name, await load()); }
        catch (OperationCanceledException) { throw; }
        catch (Exception e)
        {
            CrashLog.Write($"chart {name}", e);
            return (name, []);
        }
    }

    /// <summary>综合: the merged order. A platform: only what it ranks, in its order.</summary>
    private static List<T> Sorted<T>(List<T> all, Func<T, IReadOnlyDictionary<string, int>> ranks, string? platform) =>
        platform is null ? all : all.Where(x => ranks(x).ContainsKey(platform)).OrderBy(x => ranks(x)[platform]).ToList();

    private static FrameworkElement Ranks(IReadOnlyDictionary<string, int> ranks)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        foreach (var p in Charts.Order)
            if (ranks.TryGetValue(p, out var r))
            {
                var one = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 3 };
                one.Children.Add(Ui.Marks([p]));
                one.Children.Add(Ui.Text(r.ToString(System.Globalization.CultureInfo.InvariantCulture), 12, FontWeights.SemiBold, Ink.Secondary));
                row.Children.Add(one);
            }
        return row;
    }

    private static FrameworkElement Row(ChartSong s, int rank, List<Song> queue, int index)
    {
        var g = new Grid { Height = 60, Padding = new Thickness(8, 0, 12, 0), CornerRadius = new CornerRadius(10), ColumnSpacing = 12, Background = new SolidColorBrush(Colors.Transparent) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(34) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(46) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var n = Ui.Text(rank.ToString(System.Globalization.CultureInfo.InvariantCulture), rank <= 3 ? 20 : 16, FontWeights.Black, rank <= 3 ? Ink.Accent : Ink.Secondary);
        n.HorizontalAlignment = HorizontalAlignment.Center;
        n.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(n);
        var cover = new CoverView(s.Song.ArtworkUrl, 8, 120) { Width = 46, Height = 46, VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(cover, 1);
        g.Children.Add(cover);
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
        words.Children.Add(Ui.Text(s.Song.Title, 15, FontWeights.SemiBold));
        words.Children.Add(Ui.Text(s.Song.Artist, 12, null, Ink.Secondary));
        Grid.SetColumn(words, 2);
        g.Children.Add(words);
        var ranks = Ranks(s.Ranks);
        Grid.SetColumn(ranks, 3);
        g.Children.Add(ranks);
        Ui.Hover(g, 6);
        g.Tapped += (_, _) => _ = App.Playback.PlayAsync(queue, index);
        return g;
    }

    private static FrameworkElement Singer(MergedArtist a, int rank)
    {
        var tile = new StackPanel { Spacing = 4, Width = 120, Background = new SolidColorBrush(Colors.Transparent) };
        var photo = new CoverView(a.Avatar, 52, 300) { Width = 104, Height = 104, HorizontalAlignment = HorizontalAlignment.Center };
        tile.Children.Add(photo);
        var name = Ui.Text(a.Name, 14, FontWeights.SemiBold);
        name.HorizontalAlignment = HorizontalAlignment.Center;
        name.TextAlignment = TextAlignment.Center;
        tile.Children.Add(name);
        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center };
        line.Children.Add(Ui.Text($"#{rank}", 12, FontWeights.Bold, rank <= 3 ? Ink.Accent : Ink.Secondary));
        if (a.Trend is { } t && t != 0)
            line.Children.Add(Ui.Text(t > 0 ? $"▲{t}" : $"▼{-t}", 11, FontWeights.SemiBold,
                new SolidColorBrush(t > 0 ? global::Windows.UI.Color.FromArgb(255, 236, 65, 65) : global::Windows.UI.Color.FromArgb(255, 48, 160, 110))));
        tile.Children.Add(line);
        var ranks = Ranks(a.Ranks);
        ((FrameworkElement)ranks).HorizontalAlignment = HorizontalAlignment.Center;
        tile.Children.Add(ranks);
        Ui.Springy(tile, 0.96f);
        tile.Tapped += (_, _) =>
        {
            if (a.NeteaseId is { Length: > 0 } id) App.Window?.Open(ArtistPages.Artist(id, a.Name));
            else App.Window?.SearchFor(a.Name);
        };
        return tile;
    }
}
