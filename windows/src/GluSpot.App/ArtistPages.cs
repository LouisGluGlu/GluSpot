using GluSpot.Core.Library;
using GluSpot.Core.Net;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>An artist and an album (the Mac's MacArtistPage, MacAlbumPage): the round photo and name over their
/// songs' covers drifting behind, what they have, play / shuffle, the hot songs (all of them on request), the
/// albums and the bio.</summary>
public static class ArtistPages
{
    public static Route Artist(string id, string name) => new($"artist:{id}", pane => Build(pane, id, name));

    public static Route Album(string id, string name, string art) =>
        new($"album:{id}", pane => ListPages.Songs(pane, name, art, async ct => (await App.Netease.AlbumAsync(id, ct)).Songs, "这张专辑没有可播放的歌曲"));

    /// <summary>The song's artist, or a search for them when the song does not say who (a local or older entry).</summary>
    public static void OpenArtist(Song s)
    {
        var who = s.Artist.Split(" / ")[0].Trim();
        if (s.ArtistId.Length > 0 && s.ArtistId != "0") App.Window?.Open(Artist(s.ArtistId, who));
        else if (who.Length > 0) App.Window?.SearchFor(who);
    }

    private static FrameworkElement Build(Pane pane, string id, string name)
    {
        var page = new ListScaffold(pane);
        var col = page.Column;
        var head = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 18, Margin = new Thickness(4, 8, 0, 0) };
        var photo = new CoverView("", 55, 400) { Width = 110, Height = 110 };
        var ring = new Grid { Width = 116, Height = 116 };
        ring.Children.Add(new Border { CornerRadius = new CornerRadius(58), BorderThickness = new Thickness(3), BorderBrush = new SolidColorBrush(Color.FromArgb(217, 255, 255, 255)) });
        photo.HorizontalAlignment = HorizontalAlignment.Center;
        photo.VerticalAlignment = VerticalAlignment.Center;
        ring.Children.Add(photo);
        head.Children.Add(ring);
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 0, 8) };
        var title = Ui.Text(name, 34, FontWeights.Black, null, 2);
        words.Children.Add(title);
        var alias = Ui.Text("", 13, null, Ink.Secondary);
        words.Children.Add(alias);
        head.Children.Add(words);
        col.Children.Add(head);
        // The header: their wide picture, and their videos playing silently over it (MacArtistHeader); the photo and
        // name sit at its foot.
        var still = new CoverView("", 0, 1000) { HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch };
        var backdrop = new Grid();
        backdrop.Children.Add(still);
        var videos = new Grid();
        page.Header(backdrop, videos);
        void Foot() => head.Margin = new Thickness(4, Math.Max(8, page.HeaderHeight - ListScaffold.TopInset - 12 - 116 - 14 - (pane == Pane.Right ? 56 : 0)), 0, 0);
        page.HeaderResized += Foot;
        Foot();
        MvReel? reel = null;
        IReadOnlyList<Song> songs = [];
        var facts = Ui.Text("", 13, null, Ink.Secondary);
        facts.Margin = new Thickness(4, 0, 0, 0);
        col.Children.Add(facts);
        var body = new StackPanel { Spacing = 12 };
        body.Children.Add(new SkeletonRows(8));
        col.Children.Add(body);

        var cts = new CancellationTokenSource();
        page.Unloaded += (_, _) => cts.Cancel();
        page.Loaded += async (_, _) =>
        {
            if (body.Tag is not null) return;
            body.Tag = true;
            try
            {
                var heading = Try(() => App.Netease.ArtistHeadAsync(id, cts.Token));
                var listing = Videos(id, cts.Token);
                var (info, hot) = await App.Netease.ArtistAsync(id, cts.Token);
                songs = hot;
                photo.Url = info.Avatar;
                still.Url = info.Avatar;
                title.Text = info.Name.Length > 0 ? info.Name : name;
                alias.Text = string.Join(" · ", info.Alias);
                alias.Visibility = info.Alias.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
                facts.Text = $"{info.SongCount} 首歌曲 · {info.AlbumCount} 张专辑";
                body.Children.Clear();
                if (hot.Count > 0) Songs(body, hot, pane);
                var head2 = await heading;
                if (head2 is not null)
                {
                    if (head2.Cover.Length > 0) still.Url = head2.Cover;
                    facts.Text = string.Join(" · ", head2.Roles.Take(2).Append($"{info.SongCount} 首歌曲").Append($"{info.AlbumCount} 张专辑"));
                }
                var mvs = await listing;
                if (mvs.Count > 0)
                {
                    facts.Text += $" · {mvs.Count} 支 MV";
                    Mvs(body, mvs, page);
                    reel = new MvReel(mvs.Take(50).ToList(), () => songs) { Held = () => App.Window?.PlayerShown == true || MvViewerOpen, Mask = ListScaffold.HeaderMask };
                    videos.Children.Add(reel);
                    // Once a video shows, the still under it goes: through the video's fading foot it showed as a ghost.
                    still.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(900) };
                    reel.Covering += () => still.Opacity = 0;
                    reel.Ended += () => still.Opacity = 1;
                    void Own()
                    {
                        var s = App.Playback.Current;
                        var mine = s is not null && s.Artist.Split(['/', ',', '、', '&']).Select(x => Charts.Norm(x.Trim())).Contains(Charts.Norm(info.Name));
                        reel.Feature(mine ? MvMatch.Of(s!.Title, mvs) : null);
                    }
                    Own();
                    App.Playback.StateChanged += OnSong;
                    page.Unloaded += (_, _) => App.Playback.StateChanged -= OnSong;
                    void OnSong(object? o, EventArgs e) => page.DispatcherQueue.TryEnqueue(Own);
                }
                var albums = await Try(() => App.Netease.ArtistAlbumsAsync(id, cts.Token)) ?? [];
                if (albums.Count > 0) Albums(body, albums);
                var bio = await Try(() => App.Netease.ArtistIntroAsync(id, cts.Token)) ?? "";
                if (bio.Length > 0) Bio(body, bio);
                if (hot.Count == 0 && albums.Count == 0) body.Children.Add(new EmptyNote("未找到该歌手的资料"));
            }
            catch (OperationCanceledException) { }
            catch (NcmException e)
            {
                body.Children.Clear();
                body.Children.Add(new EmptyNote(e.Message));
            }
        };
        return page;
    }

    public static bool MvViewerOpen;

    /// <summary>Every one of their videos, a page of 50 at a time.</summary>
    private static async Task<IReadOnlyList<Mv>> Videos(string id, CancellationToken ct)
    {
        var all = new List<Mv>();
        try
        {
            for (var offset = 0; offset < 500;)
            {
                var (page, more) = await App.Netease.ArtistMvsAsync(id, offset, ct);
                all.AddRange(page.Where(m => all.All(x => x.Id != m.Id)));
                offset += page.Count;
                if (!more || page.Count == 0) break;
            }
        }
        catch (Exception e) when (e is NcmException or HttpRequestException) { }
        return all;
    }

    /// <summary>MV · n: their videos in a row; one opens over the window with its sound.</summary>
    private static void Mvs(StackPanel body, IReadOnlyList<Mv> mvs, FrameworkElement page)
    {
        body.Children.Add(Title($"MV · {mvs.Count}"));
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14 };
        foreach (var m in mvs.Take(30))
        {
            var tile = new StackPanel { Width = 240, Spacing = 4, Background = new SolidColorBrush(Colors.Transparent) };
            tile.Children.Add(new CoverView(m.Still, 14, 500) { Width = 240, Height = 135 });
            tile.Children.Add(Ui.Text(m.Name, 13, FontWeights.Medium));
            var t = TimeSpan.FromMilliseconds(m.DurationMs);
            tile.Children.Add(Ui.Text($"{(int)t.TotalMinutes}:{t.Seconds:00}", 12, null, Ink.Secondary));
            var mv = m;
            Ui.Pressable(tile, () =>
            {
                if (page.XamlRoot is null) return;
                MvViewerOpen = true;
                MvViewer.Open(mv, page.XamlRoot, () => MvViewerOpen = false);
            });
            row.Children.Add(tile);
        }
        body.Children.Add(new ScrollViewer
        {
            Content = row, HorizontalScrollMode = ScrollMode.Enabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        });
    }

    private static async Task<T?> Try<T>(Func<Task<T>> load) where T : class
    {
        try { return await load(); }
        catch (NcmException) { return null; }
    }

    private static TextBlock Title(string t)
    {
        var x = Ui.Text(t, 20, FontWeights.Bold);
        x.Margin = new Thickness(4, 12, 0, 0);
        return x;
    }

    private static void Songs(StackPanel body, IReadOnlyList<Song> hot, Pane pane)
    {
        var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        keys.Children.Add(Ui.Bordered("play", "播放热门歌曲", () => _ = App.Playback.PlayAsync(hot, 0), true));
        keys.Children.Add(Ui.Bordered("shuffle", "随机播放", () => _ = App.Playback.PlayAsync(hot.OrderBy(_ => Random.Shared.Next()).ToList(), 0)));
        body.Children.Add(keys);
        body.Children.Add(Title("热门歌曲"));
        var table = new Grid();
        var all = false;
        void Show()
        {
            table.Children.Clear();
            table.Children.Add(new SongTable(all ? hot : hot.Take(10).ToList(), pane == Pane.Left));
        }
        Show();
        body.Children.Add(table);
        if (hot.Count > 10)
        {
            TextLink? more = null;
            more = new TextLink($"查看全部 {hot.Count} 首", Ink.Accent, () =>
            {
                all = !all;
                more!.Text = all ? "收起" : $"查看全部 {hot.Count} 首";
                Show();
                Motion.FadeIn(table, 200);
            }) { HorizontalAlignment = HorizontalAlignment.Left };
            body.Children.Add(more);
        }
    }

    private static void Albums(StackPanel body, IReadOnlyList<Album> albums)
    {
        body.Children.Add(Title("专辑"));
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14 };
        foreach (var a in albums)
        {
            var tile = new StackPanel { Width = 150, Spacing = 4, Background = new SolidColorBrush(Colors.Transparent) };
            tile.Children.Add(new CoverView(a.ArtworkUrl, 14, 300) { Width = 150, Height = 150 });
            tile.Children.Add(Ui.Text(a.Name, 13, FontWeights.Medium));
            var when = a.PublishTime > 0 ? DateTimeOffset.FromUnixTimeMilliseconds(a.PublishTime).Year.ToString() : "";
            tile.Children.Add(Ui.Text(string.Join(" · ", new[] { when, a.Size > 0 ? $"{a.Size} 首" : "" }.Where(x => x.Length > 0)), 12, null, Ink.Secondary));
            Ui.Pressable(tile, () => App.Window?.Open(Album(a.Id, a.Name, a.ArtworkUrl)));
            row.Children.Add(tile);
        }
        body.Children.Add(new ScrollViewer
        {
            Content = row, HorizontalScrollMode = ScrollMode.Enabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        });
    }

    /// <summary>简介: four lines, all of it on a click.</summary>
    private static void Bio(StackPanel body, string bio)
    {
        var text = new TextBlock { Text = bio, FontSize = 14, LineHeight = 22, TextWrapping = TextWrapping.Wrap, MaxLines = 4, TextTrimming = TextTrimming.CharacterEllipsis, Opacity = 0.85 };
        var card = new StackPanel { Spacing = 6, Padding = new Thickness(16), CornerRadius = new CornerRadius(24), Background = Ink.Fill(7), Margin = new Thickness(0, 12, 0, 0) };
        card.Children.Add(Ui.Text("简介", 20, FontWeights.Bold));
        card.Children.Add(text);
        Ui.Pressable(card, () =>
        {
            text.MaxLines = text.MaxLines == 0 ? 4 : 0;
            Motion.FadeIn(text, 200);
        });
        body.Children.Add(card);
    }
}
