using GluSpot.Core.Net;
using GluSpot.Core.Settings;

namespace GluSpot.Core.Library;

/// <summary>What may be done to a platform's own playlist when the one here changes (Follow in PlatformSync.swift).</summary>
public enum Follow { Add, Remove, Merge, Rename, Delete, PullRemove }

/// <summary>Changes here taken back to the platforms. Off until the user turns it on, platform by platform; only the
/// signed-in user's own playlists are written to, and a platform only gets songs it has itself.</summary>
public sealed class PlatformSync(NeteaseApi api, QqMusic qq, SettingsStore settings)
{
    public static readonly Follow[] All = [Follow.Add, Follow.Remove, Follow.Merge, Follow.Rename, Follow.Delete, Follow.PullRemove];

    public static string Label(Follow f) => f switch
    {
        Follow.Add => "跟随添加", Follow.Remove => "跟随移除", Follow.Merge => "跟随合并", Follow.Rename => "跟随改名",
        Follow.Delete => "允许删除平台歌单", _ => "平台移除的歌，这里也移除",
    };

    private static string Raw(Follow f) => f switch
    {
        Follow.Add => "add", Follow.Remove => "remove", Follow.Merge => "merge", Follow.Rename => "rename", Follow.Delete => "delete", _ => "pullRemove",
    };

    /// <summary>The user's own playlists (PlSource.Key), true for 我喜欢 (never renamed or deleted).</summary>
    public Dictionary<string, bool> Owned { get; set; } = [];

    /// <summary>What a platform's interfaces allow (null: allowed, else why not).</summary>
    public static string? Blocked(string platform, Follow f)
    {
        if (platform == "netease" || f == Follow.PullRemove) return null;
        if (platform == "qq") return f == Follow.Rename ? "QQ 音乐改名要连同整套资料一起提交，没有验证过，暂不开放" : null;
        return "只能读取公开歌单，没有可用的写入接口";
    }

    public bool Allowed(string p, Follow f) => Blocked(p, f) is null && settings.GetBool($"sync.{p}.{Raw(f)}", false);

    public void Allow(string p, Follow f, bool on)
    {
        settings.SetBool($"sync.{p}.{Raw(f)}", on);
        settings.Save();
    }

    /// <summary>0 只读, 1 同步歌曲 (added, removed, merged), 2 完全同步 (names, deletions, removals there too).</summary>
    public int Level(string p)
    {
        if (Allowed(p, Follow.Delete) || Allowed(p, Follow.PullRemove) || Allowed(p, Follow.Rename)) return 2;
        return Allowed(p, Follow.Add) || Allowed(p, Follow.Remove) || Allowed(p, Follow.Merge) ? 1 : 0;
    }

    public void SetLevel(string p, int n)
    {
        foreach (var f in All)
            if (Blocked(p, f) is null) settings.SetBool($"sync.{p}.{Raw(f)}", n >= (f is Follow.Add or Follow.Remove or Follow.Merge ? 1 : 2));
        settings.Save();
    }

    public IReadOnlyList<PlSource> Targets(GsPlaylist list, Follow f) =>
        list.Sources.Where(s => Owned.TryGetValue(s.Key, out var liked) && Allowed(s.Platform, f) && !(liked && f is Follow.Rename or Follow.Delete)).ToList();

    public sealed record Outcome(PlSource Source, int Done, IReadOnlyList<string> Missing, string Error = "");

    /// <summary>A song's id for the write calls of <paramref name="platform"/>; null when the platform doesn't have it.</summary>
    public async Task<string?> IdOnAsync(string platform, GsSong s)
    {
        if (s.Ids.TryGetValue(platform, out var id))
            return platform == "qq" ? (QqIds.Number(id) is { Length: > 0 } n ? n : null) : id;
        var song = new Song("", s.Title, s.Artist, s.Album, "", s.DurationMs);
        try
        {
            if (platform == "qq") return await qq.TwinAsync(song) is { } t && QqIds.Number(t) is { Length: > 0 } n ? n : null;
            return (await api.MatchAsync(song))?.Id;
        }
        catch (NcmException) { return null; }
        catch (HttpRequestException) { return null; }
    }

    private async Task<HashSet<string>> PresentAsync(PlSource src) =>
        src.Platform == "qq"
            ? (await qq.PlaylistTracksAsync(src.Id)).Select(s => QqIds.Number(s.Id)).ToHashSet()
            : await api.PlaylistTrackIdsAsync(src.Id);

    /// <summary>Adds songs to (or takes them out of) the platform playlists <paramref name="list"/> comes from, where
    /// <paramref name="f"/> is allowed.</summary>
    public async Task<IReadOnlyList<Outcome>> SongsAsync(GsPlaylist list, IReadOnlyList<GsSong> songs, bool add, Follow f)
    {
        var output = new List<Outcome>();
        foreach (var src in Targets(list, f))
        {
            var found = new List<(GsSong Song, string? Id)>();
            foreach (var s in songs) found.Add((s, await IdOnAsync(src.Platform, s)));
            var missing = found.Where(x => x.Id is null).Select(x => x.Song.Title).ToList();
            try
            {
                var have = await PresentAsync(src);
                var seen = new HashSet<string>();
                var ids = found.Where(x => x.Id is not null).Select(x => x.Id!).Where(i => seen.Add(i) && have.Contains(i) != add).ToList();
                // Oldest first, so the platform ends up in the same order as here.
                var reversed = Enumerable.Reverse(ids).ToList();
                for (var at = 0; at < reversed.Count; at += 100)
                {
                    var part = reversed.Skip(at).Take(100).ToList();
                    if (src.Platform == "qq") await qq.SetInPlaylistAsync(src.Id, part, add);
                    else if (Owned.GetValueOrDefault(src.Key) && part.Count <= 20) foreach (var i in part) await api.LikeAsync(i, add);
                    else await api.SetInPlaylistAsync(src.Id, part, add);
                }
                output.Add(new Outcome(src, ids.Count, add ? missing : []));
            }
            catch (Exception e) when (e is NcmException or HttpRequestException) { output.Add(new Outcome(src, 0, missing, e.Message)); }
        }
        return output;
    }

    public async Task<IReadOnlyList<Outcome>> RenameAsync(GsPlaylist list, string name)
    {
        var output = new List<Outcome>();
        foreach (var src in Targets(list, Follow.Rename))
        {
            try { await api.RenamePlaylistAsync(src.Id, name); output.Add(new Outcome(src, 1, [])); }
            catch (Exception e) when (e is NcmException or HttpRequestException) { output.Add(new Outcome(src, 0, [], e.Message)); }
        }
        return output;
    }

    /// <summary>Deletes the platform's own playlist; asked for each time, cannot be undone here.</summary>
    public async Task<Outcome> DeleteAsync(PlSource src)
    {
        if (!Owned.TryGetValue(src.Key, out var liked) || liked || !Allowed(src.Platform, Follow.Delete)) return new Outcome(src, 0, [], "没有权限");
        try
        {
            if (src.Platform == "qq") await qq.DeletePlaylistAsync(src.Id); else await api.DeletePlaylistAsync(src.Id);
            return new Outcome(src, 1, []);
        }
        catch (Exception e) when (e is NcmException or HttpRequestException) { return new Outcome(src, 0, [], e.Message); }
    }

    public static string Name(string p) => p switch
    {
        "netease" => "网易云音乐", "qq" => "QQ 音乐", "soda" => "汽水音乐", "kugou" => "酷狗音乐", "kuwo" => "酷我音乐",
        "apple" => "Apple Music", "spotify" => "Spotify", "file" => "文件", _ => "本地",
    };

    public static string Say(IEnumerable<Outcome> list, string verb) => string.Join("\n", list.Select(o =>
        $"{Name(o.Source.Platform)}「{o.Source.Name}」：" + (o.Error.Length > 0 ? $"失败，{o.Error}"
            : o.Missing.Count > 0 ? $"{verb} {o.Done} 首，{o.Missing.Count} 首该平台无音源（{string.Join("、", o.Missing.Take(3))}{(o.Missing.Count > 3 ? "…" : "")}）"
            : $"{verb} {o.Done} 首")));
}
