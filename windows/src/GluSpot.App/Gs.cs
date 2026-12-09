using GluSpot.Core.Library;
using GluSpot.Core.Net;

namespace GluSpot.App;

/// <summary>GluSpot's own playlists in the app (GsModel.swift): every playlist of the signed-in accounts is one, read
/// when it is first needed, and changes go back to the platforms where the user allowed it.</summary>
public static class Gs
{
    public static GsStore Store { get; private set; } = null!;
    public static UndoLog Undo { get; } = new();
    public static PlatformSync Sync { get; private set; } = null!;

    /// <summary>The accounts' playlists as the platforms list them (NetEase's first is 我喜欢的音乐).</summary>
    public static IReadOnlyList<Playlist> NeteaseLists { get; private set; } = [];
    public static IReadOnlyList<Playlist> QqLists { get; private set; } = [];

    /// <summary>Lists changed (a change here, a platform read, an undo).</summary>
    public static event Action? Changed;

    public static void Start()
    {
        Store = new GsStore(GluSpot.Windows.AppFolders.PlaylistsFile);
        Sync = new PlatformSync(App.Netease, App.Qq, App.Settings);
        Undo.Limit = (int)(App.Settings.GetDouble("gs.undo") ?? 5);
        Store.Changed += () => Changed?.Invoke();
        Undo.Changed += () => Changed?.Invoke();
    }

    /// <summary>What the 歌单 page shows: the living lists, 收藏 only once it has songs.</summary>
    public static IReadOnlyList<GsPlaylist> Lists => Store.Live.Where(l => l.Id != GsStore.Favorites || l.LiveSongs.Count > 0).ToList();

    public static string Name(string id) => Store.List(id)?.Name ?? "";

    public static void Say(string text) => App.Window?.ShowError(text);

    /// <summary>Reads the accounts' playlists and makes each one a list here.</summary>
    public static async Task RefreshAsync()
    {
        try { NeteaseLists = App.Account is { } a ? await App.Netease.PlaylistsAsync(a.UserId) : []; }
        catch (Exception e) when (e is NcmException or HttpRequestException) { }
        try { QqLists = App.QqAccount is not null ? await App.Qq.PlaylistsAsync() : []; }
        catch (Exception e) when (e is NcmException or HttpRequestException) { }
        Mirror();
    }

    /// <summary>Every playlist of the signed-in accounts is one here.</summary>
    public static void Mirror()
    {
        var ne = NeteaseLists.Select((p, i) => (Src: new PlSource("netease", p.Id, p.Title, Art: p.ArtworkUrl, Count: p.TrackCount), Liked: p.Owned ? i == 0 : (bool?)null));
        var q = QqLists.Select(p => (Src: new PlSource("qq", p.Id, p.Title, Art: p.ArtworkUrl, Count: p.TrackCount), Liked: p.Owned ? p.Id == QqMusic.Liked : (bool?)null));
        var all = ne.Concat(q).ToList();
        Sync.Owned = all.Where(x => x.Liked is not null).GroupBy(x => x.Src.Key).ToDictionary(g => g.Key, g => g.First().Liked!.Value);
        Store.Mirror(all.Select(x => x.Src).ToList());
    }

    private static bool SignedIn(string platform) => platform switch
    {
        "netease" => App.Account is not null,
        "qq" => App.QqAccount is not null,
        _ => false,
    };

    private static Task<IReadOnlyList<Song>> TracksAsync(PlSource src) =>
        src.Platform == "qq" ? App.Qq.PlaylistTracksAsync(src.Id) : App.Netease.PlaylistTracksAsync(src.Id);

    /// <summary>Reads the account sources of a list; the new songs' keys.</summary>
    public static async Task<IReadOnlyList<string>> PullSourcesAsync(string id)
    {
        if (Store.List(id) is not { } l) return [];
        var added = new List<string>();
        foreach (var src in l.Sources.Where(s => s.Url.Length == 0))
        {
            if (!SignedIn(src.Platform)) continue;
            IReadOnlyList<Song> songs;
            try { songs = await TracksAsync(src); }
            catch (Exception e) when (e is NcmException or HttpRequestException) { continue; }
            // Nothing at all is more likely a refusal than an emptied playlist.
            if (songs.Count == 0 && src.Count > 0) continue;
            added.AddRange(Store.Pull(id, src, songs.Select(s => GsSong.Of(s)).ToList(), Sync.Allowed(src.Platform, Follow.PullRemove)).Added);
        }
        return added;
    }

    /// <summary>Never read from its platforms yet.</summary>
    public static bool Unread(GsPlaylist l) => l.Songs.IsEmpty && l.Sources.Any(s => s.Url.Length == 0 && s.ReadAt == 0);

    /// <summary>GluSpot songs as playable songs: a known id as is, else searched on a signed-in platform and remembered.</summary>
    public static async Task<IReadOnlyList<Song>> ResolveAsync(string id)
    {
        if (Store.List(id) is not { } list) return [];
        var platforms = new List<string>();
        if (App.Account is not null) platforms.Add("netease");
        if (App.QqAccount is not null) platforms.Add("qq");
        var found = new Dictionary<string, IReadOnlyDictionary<string, string>>();
        var output = new List<Song>();
        foreach (var s in list.LiveSongs)
        {
            var pick = platforms.Select(p => s.Ids.GetValueOrDefault(p)).FirstOrDefault(x => x is not null);
            if (pick is null && !s.Ids.ContainsKey("import"))
            {
                var probe = new Song("", s.Title, s.Artist, s.Album, "", s.DurationMs);
                foreach (var p in platforms)
                {
                    try { pick = p == "netease" ? (await App.Netease.MatchAsync(probe))?.Id : await App.Qq.TwinAsync(probe); }
                    catch (Exception e) when (e is NcmException or HttpRequestException) { }
                    if (pick is not null) { found[s.Key] = new Dictionary<string, string> { [p] = pick }; break; }
                }
            }
            if ((pick ?? s.Ids.Values.FirstOrDefault()) is { } i) output.Add(s.ToSong(i));
        }
        Store.RememberIds(found);
        return output;
    }

    /// <summary>A list's songs, read from its platforms first when it never was.</summary>
    public static async Task<IReadOnlyList<Song>> SongsAsync(string id)
    {
        if (Store.List(id) is { } l && Unread(l)) await PullSourcesAsync(id);
        return await ResolveAsync(id);
    }

    /// <summary>Runs a change so that it can be taken back (撤回).</summary>
    public static T Noted<T>(string kind, string id, string label, Func<T> change) => Store.Recorded(Undo, kind, id, label, change);

    private static void Noted(string kind, string id, string label, Action change) => Noted(kind, id, label, () => { change(); return 0; });

    /// <summary>Takes back the newest change.</summary>
    public static UndoStep? TakeBack()
    {
        if (Undo.Pop() is not { } step) return null;
        if (step.Order is { } o) Order = o; else Store.Revert(step);
        return step;
    }

    /// <summary>Songs added here go to the platforms the list comes from, where allowed.</summary>
    public static void FollowSongs(string listId, IReadOnlyList<GsSong> songs, bool add)
    {
        if (Store.List(listId) is not { } l || songs.Count == 0) return;
        var f = add ? Follow.Add : Follow.Remove;
        if (Sync.Targets(l, f).Count == 0) return;
        _ = Run();
        async Task Run() => Say(PlatformSync.Say(await Sync.SongsAsync(l, songs, add, f), add ? "已同步添加" : "已同步移除"));
    }

    public static string Create(string name) => Noted("create", "", $"新建「{name}」", () => Store.Create(name));

    public static void Rename(string id, string name)
    {
        if (Store.List(id) is not { } l) return;
        Noted("rename", id, $"「{l.Name}」改名为「{name}」", () => Store.Rename(id, name));
        _ = Run();
        async Task Run()
        {
            var r = await Sync.RenameAsync(l, name);
            if (r.Count > 0) Say(r.All(o => o.Error.Length == 0) ? "平台上的歌单也已改名" : PlatformSync.Say(r, "改名"));
        }
    }

    /// <summary>The platform playlists that may go along with a list (asked about each time).</summary>
    public static IReadOnlyList<PlSource> DeletableSources(string id) => Store.List(id) is { } l ? Sync.Targets(l, Follow.Delete) : [];

    public static void Delete(string id) => Noted("delete", id, $"删除「{Name(id)}」", () => Store.Delete(id));

    public static async Task DeleteOnPlatformsAsync(IReadOnlyList<PlSource> sources)
    {
        var r = new List<PlatformSync.Outcome>();
        foreach (var s in sources) r.Add(await Sync.DeleteAsync(s));
        Say(string.Join("\n", r.Select(o => $"{PlatformSync.Name(o.Source.Platform)}「{o.Source.Name}」" + (o.Error.Length == 0 ? "已删除" : $"没有删除：{o.Error}"))));
        await RefreshAsync();
    }

    public static IReadOnlyList<PlSource> MergeTargets(string id) => Store.List(id) is { } l ? Sync.Targets(l, Follow.Merge) : [];

    /// <summary>Pours one list into another (both read first), and the new songs into the target's platform playlists
    /// where 跟随合并 is on.</summary>
    public static async Task MergeAsync(string a, string into, bool remove)
    {
        if (Store.List(into) is not { } target) return;
        foreach (var id in new[] { a, into })
            if (Store.List(id)?.Sources.Any(s => s.Url.Length == 0 && s.ReadAt == 0) == true) await PullSourcesAsync(id);
        var m = Noted("merge", into, $"把「{Name(a)}」并入「{target.Name}」", () => Store.Merge(a, into, remove));
        Say($"已并入「{target.Name}」，新增 {m.Added.Count} 首" + (m.Same > 0 ? $"，{m.Same} 首相同已合为一首" : ""));
        if (m.Added.Count > 0 && Sync.Targets(target, Follow.Merge).Count > 0)
        {
            var r = await Sync.SongsAsync(target, m.Added, true, Follow.Merge);
            var missing = r.SelectMany(o => o.Missing.Select(x => $"{PlatformSync.Name(o.Source.Platform)}：{x}")).ToList();
            Say(PlatformSync.Say(r, "已添加") + (missing.Count == 0 ? "" : "\n这些歌平台没有音源：\n" + string.Join("\n", missing.Take(8))));
        }
    }

    /// <summary>A platform playlist out of a merged list: as it is now, else as last read. <paramref name="split"/>:
    /// taken out of it.</summary>
    public static async Task<string> RestorePlatformAsync(string listId, PlSource src, bool split)
    {
        if (Store.List(listId) is not { } l) return "";
        List<GsSong>? read = null;
        if (src.Url.Length == 0 && SignedIn(src.Platform))
        {
            try { read = (await TracksAsync(src)).Select(s => GsSong.Of(s)).ToList(); }
            catch (Exception e) when (e is NcmException or HttpRequestException) { }
            if (read?.Count == 0) read = null;
        }
        var songs = read ?? l.Songs.Where(s => s.From.Contains(src.Key)).ToList();
        if (songs.Count == 0) return $"读不到「{src.Name}」，本地也没有它的记录";
        var how = read is null ? "（平台读不到，按上次的记录）" : "";
        if (split)
        {
            var r = Noted("split", listId, $"从「{l.Name}」拆出「{src.Name}」", () => Store.Split(listId, src, songs));
            return $"已拆出「{Name(r.Id)}」{songs.Count} 首{how}，「{l.Name}」移出 {r.Taken} 首" + (r.Shared > 0 ? $"，{r.Shared} 首别处也有，保留" : "");
        }
        var id = Noted("restore", "", $"恢复了「{src.Name}」", () => Store.RestoreAsNew(src, songs));
        return $"已新增「{Name(id)}」{songs.Count} 首{how}";
    }

    // 加入歌单

    public sealed record Target(string Key, string Platform, string Name, string PlaylistId);

    /// <summary>Every playlist of the user's own on a platform (我喜欢 first).</summary>
    public static IReadOnlyList<Target> Targets(string platform) => platform switch
    {
        "gluspot" => Store.Live.Select(l => new Target("gs:" + l.Id, platform, l.Name, l.Id)).ToList(),
        "netease" when App.Account is not null => NeteaseLists.Where(p => p.Owned).Select((p, i) =>
            i == 0 ? new Target("netease:liked", platform, "我喜欢的音乐", p.Id) : new Target("netease:" + p.Id, platform, p.Title, p.Id)).ToList(),
        "qq" when App.QqAccount is not null => QqLists.Where(p => p.Owned).OrderBy(p => p.Id == QqMusic.Liked ? 0 : 1)
            .Select(p => new Target("qq:" + p.Id, platform, p.Title, p.Id)).ToList(),
        _ => [],
    };

    /// <summary>Adds songs to a playlist on any platform (songs from another platform are matched by title, artist and length).</summary>
    public static async Task AddAsync(IReadOnlyList<Song> songs, Target t)
    {
        songs = songs.Where(s => !Dj.IsVoice(s.Id)).ToList();
        if (songs.Count == 0) return;
        if (t.Platform == "gluspot")
        {
            var now = GsClock.Now();
            var fresh = songs.Where(s => !Store.Contains(t.PlaylistId, s)).ToList();
            Noted("add", t.PlaylistId, $"加入「{t.Name}」{fresh.Count} 首", () => Store.AddAll(t.PlaylistId, fresh.Select((s, i) => GsSong.Of(s, now - i)).ToList(), revive: true));
            FollowSongs(t.PlaylistId, fresh.Select(s => GsSong.Of(s)).ToList(), true);
            Say($"已加入「{t.Name}」{songs.Count} 首");
            return;
        }
        var ids = new List<string>();
        foreach (var s in songs)
            if (await Sync.IdOnAsync(t.Platform, GsSong.Of(s)) is { } i && !ids.Contains(i)) ids.Add(i);
        try
        {
            if (t.Key == "netease:liked") foreach (var i in ids) await App.Netease.LikeAsync(i, true);
            else if (t.Platform == "netease") await App.Netease.SetInPlaylistAsync(t.PlaylistId, ids, true);
            else await App.Qq.SetInPlaylistAsync(t.PlaylistId, ids, true);
        }
        catch (Exception e) when (e is NcmException or HttpRequestException) { Say($"没有加进「{t.Name}」：{e.Message}"); return; }
        // The list here that comes from it gets them too.
        var key = $"{t.Platform}:{t.PlaylistId}";
        if (Store.Live.FirstOrDefault(l => l.Sources.Any(s => s.Key == key)) is { } here)
        {
            var now = GsClock.Now();
            Store.AddAll(here.Id, songs.Select((s, i) => GsSong.Of(s, now - i) with { From = [key] }).ToList(), revive: true);
        }
        var missing = songs.Count - ids.Count;
        Say($"已加入「{t.Name}」{ids.Count} 首" + (missing > 0 ? $"，{missing} 首在{(t.Platform == "qq" ? "QQ 音乐" : "网易云")}找不到" : ""));
    }

    /// <summary>Takes songs out of a GluSpot list (and its platforms where 跟随移除 is on).</summary>
    public static void Remove(IReadOnlyList<Song> songs, string id)
    {
        if (Store.List(id) is not { } l) return;
        var gone = songs.Select(x => l.Songs.FirstOrDefault(s => s.Key == GsSong.KeyOf(x.Title, x.Artist))).OfType<GsSong>().ToList();
        Noted("remove", id, $"从「{l.Name}」删除 {songs.Count} 首", () => { foreach (var s in songs) Store.Remove(id, GsSong.KeyOf(s.Title, s.Artist)); });
        FollowSongs(id, gone, false);
        Say($"已删除 {songs.Count} 首");
    }

    // The tiles' order

    /// <summary>The order the user gave the tiles (list ids); new lists go after their natural neighbour.</summary>
    public static IReadOnlyList<string> Order
    {
        get => (App.Settings.GetString("gs.order") ?? "").Split('\n', StringSplitOptions.RemoveEmptyEntries);
        set
        {
            App.Settings.SetString("gs.order", string.Join("\n", value));
            App.Settings.Save();
            Changed?.Invoke();
        }
    }

    public static IReadOnlyList<GsPlaylist> Ordered()
    {
        var all = Lists;
        var known = all.Select(l => l.Id).ToHashSet();
        var output = Order.Where(known.Contains).ToList();
        for (var i = 0; i < all.Count; i++)
        {
            if (output.Contains(all[i].Id)) continue;
            var prev = all.Take(i).LastOrDefault(p => output.Contains(p.Id));
            output.Insert(prev is null ? 0 : output.IndexOf(prev.Id) + 1, all[i].Id);
        }
        return output.Select(id => all.First(l => l.Id == id)).ToList();
    }

    public static void ToFront(string id)
    {
        var before = Ordered().Select(l => l.Id).ToList();
        Undo.Push(new UndoStep(GsClock.Now(), "order", "调整了歌单顺序", "") { Order = [.. before] });
        Order = before.Where(x => x != id).Prepend(id).ToList();
    }
}
