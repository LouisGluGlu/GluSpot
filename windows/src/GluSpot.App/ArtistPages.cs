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
                var (info, hot) = await App.Netease.ArtistAsync(id, cts.Token);
                photo.Url = info.Avatar;
                title.Text = info.Name.Length > 0 ? info.Name : name;
                alias.Text = string.Join(" · ", info.Alias);
                alias.Visibility = info.Alias.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
                facts.Text = $"{info.SongCount} 首歌曲 · {info.AlbumCount} 张专辑";
                page.Stream(ListScaffold.Arts(hot));
                body.Children.Clear();
                if (hot.Count > 0) Songs(body, hot, pane);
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
