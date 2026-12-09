using GluSpot.Core.Library;
using GluSpot.Core.Net;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace GluSpot.App;

/// <summary>The sheets and menus the GluSpot lists share (MacLists.swift).</summary>
public static class GsMenu
{
    private static ContentDialog? Sheet(string title, object content, string primary, string close = "取消")
    {
        if (App.Window?.Content is not FrameworkElement root) return null;
        return new ContentDialog
        {
            XamlRoot = root.XamlRoot, RequestedTheme = root.ActualTheme, Title = title, Content = content,
            PrimaryButtonText = primary, CloseButtonText = close, DefaultButton = ContentDialogButton.Primary,
        };
    }

    /// <summary>A name typed in a sheet; null when cancelled or empty.</summary>
    public static async Task<string?> AskNameAsync(string title, string initial, string primary)
    {
        var box = new TextBox { Text = initial, PlaceholderText = "歌单名称", MinWidth = 320 };
        box.Loaded += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectAll(); };
        if (Sheet(title, box, primary) is not { } d) return null;
        box.KeyDown += (_, e) => { if (e.Key == global::Windows.System.VirtualKey.Enter) { d.Hide(); box.Tag = true; } };
        var r = await d.ShowAsync();
        var name = box.Text.Trim();
        return (r == ContentDialogResult.Primary || box.Tag is true) && name.Length > 0 ? name : null;
    }

    /// <summary>A question with a yes; <paramref name="checks"/> are asked along with it, their answers given back.</summary>
    public static async Task<bool[]?> ConfirmAsync(string title, string text, string primary, params (string Label, bool On)[] checks)
    {
        var col = new StackPanel { Spacing = 10, MaxWidth = 420 };
        col.Children.Add(Ui.Text(text, 14, null, null, 8));
        var boxes = checks.Select(c => new CheckBox { Content = c.Label, IsChecked = c.On }).ToList();
        foreach (var b in boxes) col.Children.Add(b);
        if (Sheet(title, col, primary) is not { } d) return null;
        return await d.ShowAsync() == ContentDialogResult.Primary ? boxes.Select(b => b.IsChecked == true).ToArray() : null;
    }

    /// <summary>加入歌单: GluSpot's lists, then the accounts' own playlists by platform.</summary>
    public static MenuFlyoutSubItem AddTo(Func<IReadOnlyList<Song>> songs)
    {
        var sub = new MenuFlyoutSubItem { Text = "加入歌单" };
        void Fill(string header, IReadOnlyList<Gs.Target> targets)
        {
            if (targets.Count == 0) return;
            if (sub.Items.Count > 0) sub.Items.Add(new MenuFlyoutSeparator());
            sub.Items.Add(new MenuFlyoutItem { Text = header, IsEnabled = false });
            foreach (var t in targets)
            {
                var item = new MenuFlyoutItem { Text = t.Name };
                item.Click += (_, _) => _ = Gs.AddAsync(songs(), t);
                sub.Items.Add(item);
            }
        }
        var make = new MenuFlyoutItem { Text = "新建歌单…" };
        make.Click += async (_, _) =>
        {
            if (await AskNameAsync("新建歌单", "", "新建") is not { } name) return;
            var id = Gs.Create(name);
            await Gs.AddAsync(songs(), new Gs.Target("gs:" + id, "gluspot", name, id));
        };
        sub.Items.Add(make);
        Fill("GluSpot", Gs.Targets("gluspot"));
        Fill("网易云音乐", Gs.Targets("netease"));
        Fill("QQ 音乐", Gs.Targets("qq"));
        return sub;
    }

    /// <summary>Renames a list (and, where 跟随改名 is on, its platform playlists).</summary>
    public static async Task RenameAsync(string id)
    {
        if (await AskNameAsync("重命名歌单", Gs.Name(id), "完成") is { } name && name != Gs.Name(id)) Gs.Rename(id, name);
    }

    /// <summary>Deletes a list here; the platform playlists only when allowed and ticked.</summary>
    public static async Task<bool> DeleteAsync(string id)
    {
        var platform = Gs.DeletableSources(id);
        var checks = platform.Select(s => ($"同时删除{PlatformSync.Name(s.Platform)}上的「{s.Name}」（不能撤回）", false)).ToArray();
        if (await ConfirmAsync($"删除「{Gs.Name(id)}」？", "可以在歌单页撤回，或从「已删除的歌单」里恢复。", "删除", checks) is not { } answers) return false;
        Gs.Delete(id);
        var gone = platform.Where((_, i) => answers[i]).ToList();
        if (gone.Count > 0) await Gs.DeleteOnPlatformsAsync(gone);
        else Gs.Say($"已删除「{Gs.Name(id)}」");
        return true;
    }

    /// <summary>并入…: every other list.</summary>
    public static MenuFlyoutSubItem MergeInto(string id)
    {
        var sub = new MenuFlyoutSubItem { Text = "并入…" };
        foreach (var l in Gs.Ordered().Where(l => l.Id != id))
        {
            var item = new MenuFlyoutItem { Text = l.Name };
            item.Click += async (_, _) =>
            {
                var follow = Gs.MergeTargets(l.Id);
                var note = follow.Count == 0 ? "两边的歌合在一起，相同的歌只留一首。"
                    : $"两边的歌合在一起，相同的歌只留一首；新增的歌也会加到{string.Join("、", follow.Select(s => $"{PlatformSync.Name(s.Platform)}「{s.Name}」"))}。";
                if (await ConfirmAsync($"把「{Gs.Name(id)}」并入「{l.Name}」？", note, "并入", ($"并入后删除「{Gs.Name(id)}」", true)) is not { } a) return;
                await Gs.MergeAsync(id, l.Id, a[0]);
            };
            sub.Items.Add(item);
        }
        sub.IsEnabled = sub.Items.Count > 0;
        return sub;
    }

    /// <summary>恢复平台歌单: each platform playlist the list is made of, as a list of its own again.</summary>
    public static MenuFlyoutSubItem RestorePlatform(GsPlaylist l)
    {
        var sub = new MenuFlyoutSubItem { Text = "恢复平台歌单" };
        var split = l.Sources.Count > 1;
        foreach (var src in l.Sources)
        {
            var item = new MenuFlyoutItem { Text = $"{PlatformSync.Name(src.Platform)}「{src.Name}」" + (split ? "（拆出）" : "") };
            item.Click += async (_, _) => Gs.Say(await Gs.RestorePlatformAsync(l.Id, src, split));
            sub.Items.Add(item);
        }
        sub.IsEnabled = sub.Items.Count > 0;
        return sub;
    }

    public static async Task PlayAsync(string id, bool shuffle = false, bool next = false)
    {
        var songs = await Gs.SongsAsync(id);
        if (songs.Count == 0) { Gs.Say("这个歌单里没有能播放的歌"); return; }
        if (next) { foreach (var s in songs.Reverse()) await App.Playback.PlayNextAsync(s); Gs.Say($"{songs.Count} 首将在下一首播放"); return; }
        await App.Playback.PlayAsync(shuffle ? songs.OrderBy(_ => Random.Shared.Next()).ToList() : songs, 0);
    }

    /// <summary>The tile's cover: the platform playlist's, else the newest song's.</summary>
    public static string Art(GsPlaylist l) => l.SourceArt is { Length: > 0 } a ? a : l.LiveSongs.FirstOrDefault(s => s.Art.Length > 0)?.Art ?? "";

    public static string[] Marks(GsPlaylist l) => l.Platforms.Count == 0 ? ["gluspot"] : [.. l.Platforms];
}

/// <summary>One GluSpot list (MacGsListPage): read from its platforms when never read or a while ago, its songs matched to
/// what a signed-in platform plays.</summary>
public static class GsListPage
{
    public static Route Open(string id) => new($"gs:{id}", pane => Build(pane, id));

    private static FrameworkElement Build(Pane pane, string id)
    {
        var l = Gs.Store.List(id);
        var page = new ListScaffold(pane);
        var head = new ListHead(l is null ? "" : GsMenu.Art(l), l?.Name ?? "", "", pane);
        page.Column.Children.Add(head);
        var rows = new Grid();
        rows.Children.Add(new SkeletonRows(8) { Margin = new Thickness(0, 12, 0, 0) });
        page.Column.Children.Add(rows);
        var cts = new CancellationTokenSource();
        page.Unloaded += (_, _) => cts.Cancel();

        IReadOnlyList<Song> songs = [];
        void Show()
        {
            rows.Children.Clear();
            if (Gs.Store.List(id) is not { } now) { rows.Children.Add(new EmptyNote("这个歌单已删除")); return; }
            head.Sub = $"{songs.Count} 首" + (now.Platforms.Count > 0 ? " · " + string.Join("、", now.Platforms.Select(PlatformSync.Name)) : "");
            if (songs.Count == 0) { rows.Children.Add(new EmptyNote("这个歌单里还没有歌，在歌曲上右键「加入歌单」")); return; }
            var arts = ListScaffold.Arts(songs);
            head.SetArts(arts);
            page.Stream(arts);
            rows.Children.Add(new SongTable(songs, pane == Pane.Left) { ListId = id, Removed = () => _ = Reload(false) });
        }
        async Task Reload(bool pull)
        {
            if (pull) await Gs.PullSourcesAsync(id);
            if (cts.IsCancellationRequested) return;
            songs = await Gs.ResolveAsync(id);
            if (!cts.IsCancellationRequested) Show();
        }

        head.Buttons.Children.Add(Ui.Bordered("play", "播放", () => { if (songs.Count > 0) _ = App.Playback.PlayAsync(songs, 0); }, true));
        head.Buttons.Children.Add(Ui.Bordered("shuffle", "随机播放", () => { if (songs.Count > 0) _ = App.Playback.PlayAsync(songs.OrderBy(_ => Random.Shared.Next()).ToList(), 0); }));
        var menu = new MenuFlyout { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft };
        var more = new Button { Content = Icons.Make("ellipsis-horizontal", 16), Flyout = menu, CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 7, 10, 7) };
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            if (Gs.Store.List(id) is not { } now) return;
            var rename = new MenuFlyoutItem { Text = "重命名…" };
            rename.Click += async (_, _) => { await GsMenu.RenameAsync(id); head.Title = Gs.Name(id); };
            menu.Items.Add(rename);
            var refresh = new MenuFlyoutItem { Text = "从平台重新读取", IsEnabled = now.Sources.Count > 0 };
            refresh.Click += (_, _) => _ = Reload(true);
            menu.Items.Add(refresh);
            menu.Items.Add(GsMenu.RestorePlatform(now));
            menu.Items.Add(new MenuFlyoutSeparator());
            var del = new MenuFlyoutItem { Text = "删除歌单…" };
            del.Click += async (_, _) => { if (await GsMenu.DeleteAsync(id)) App.Window?.Back(); };
            menu.Items.Add(del);
        };
        head.Buttons.Children.Add(more);

        page.Loaded += async (_, _) =>
        {
            if (rows.Tag is not null) return;
            rows.Tag = true;
            try
            {
                songs = await Gs.SongsAsync(id);
                if (cts.IsCancellationRequested) return;
                Show();
                // Read again when it was a while ago, as the Mac does.
                var stale = Gs.Store.List(id)?.Sources.Any(s => s.Url.Length == 0 && GsClock.Now() - s.ReadAt > 90_000) == true;
                if (stale && (await Gs.PullSourcesAsync(id)).Count > 0 && !cts.IsCancellationRequested) await Reload(false);
            }
            catch (OperationCanceledException) { }
            catch (Exception e) when (e is NcmException or HttpRequestException)
            {
                rows.Children.Clear();
                rows.Children.Add(new EmptyNote(e.Message));
            }
        };
        return page;
    }
}
