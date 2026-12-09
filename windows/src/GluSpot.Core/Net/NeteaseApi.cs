using System.Text.Json.Nodes;
using GluSpot.Core.Lyrics;

namespace GluSpot.Core.Net;

/// <summary>The NetEase operations the app uses; a port of <c>apple/GluSpot/Net/NeteaseApi.swift</c>
/// (same endpoints and crypto). Phase 1 covers sign-in, search and playing.</summary>
public sealed class NeteaseApi(NcmClient client)
{
    public NcmClient Client { get; } = client;

    internal static JsonObject Ok(JsonObject body)
    {
        var code = body.Int("code", -1);
        if (code is 301 or 401 or 403) throw new NcmException("auth_required", "登录已失效，请重新扫码登录");
        if (code != 200)
        {
            var m = body.Str("message");
            throw new NcmException("invalid_response", m.Length == 0 ? $"音乐服务请求失败（{code}）" : m);
        }
        return body;
    }

    // Sign-in

    public async Task<string> QrKeyAsync(CancellationToken ct = default)
    {
        var key = Ok(await Client.RequestAsync("/api/login/qrcode/unikey", new() { ["type"] = 3 }, ct: ct)).Str("unikey");
        if (key.Length == 0) throw new NcmException("invalid_response", "没有拿到登录二维码");
        return key;
    }

    public static string QrUrl(string key) => $"https://music.163.com/login?codekey={key}";

    public async Task<QrState> QrCheckAsync(string key, CancellationToken ct = default)
    {
        var body = await Client.RequestAsync("/api/login/qrcode/client/login", new() { ["key"] = key, ["type"] = 3 }, ct: ct);
        return QrStateOf(body.Int("code"));
    }

    internal static QrState QrStateOf(int code) => code switch
    {
        800 => QrState.Expired,
        801 => QrState.Waiting,
        802 => QrState.Scanned,
        803 => QrState.Confirmed,
        _ => throw new NcmException("invalid_response", "登录服务异常，请刷新二维码"),
    };

    public async Task<Account?> AccountAsync(CancellationToken ct = default)
    {
        var body = await Client.RequestAsync("/api/w/nuser/account/get", [], NcmClient.Crypto.Weapi, ct);
        var p = body.Obj("profile");
        if (body.Int("code") != 200 || p.Long("userId") <= 0) return null;
        return new Account(p.Str("userId"), p.Str("nickname"), Art.Https(p.Str("avatarUrl")));
    }

    // Library

    public async Task<IReadOnlyList<Song>> SearchAsync(string query, CancellationToken ct = default)
    {
        var body = Ok(await Client.RequestAsync("/api/cloudsearch/pc", new()
        {
            ["s"] = query, ["type"] = 1, ["limit"] = 30, ["offset"] = 0, ["total"] = true,
        }, ct: ct));
        return body.Obj("result").List("songs").Select(ParseSong).ToList();
    }

    /// <summary>Singers by name (apple Artists.swift searchArtists): the search page shows the one the query names.</summary>
    public async Task<IReadOnlyList<ArtistInfo>> SearchArtistsAsync(string query, int limit = 3, CancellationToken ct = default)
    {
        var body = Ok(await Client.RequestAsync("/api/cloudsearch/pc", new()
        {
            ["s"] = query, ["type"] = 100, ["limit"] = limit, ["offset"] = 0,
        }, ct: ct));
        return body.Obj("result").List("artists").Select(ParseArtist).ToList();
    }

    private static ArtistInfo ParseArtist(JsonObject a) =>
        new(a.Str("id"), a.Str("name"), Art.Https(a.Str("picUrl").Length > 0 ? a.Str("picUrl") : a.Str("img1v1Url")),
            a["alias"] is JsonArray al ? al.Select(x => x?.ToString() ?? "").Where(x => x.Length > 0).ToList() : [],
            a.Int("musicSize"), a.Int("albumSize"));

    /// <summary>What the field's text may be heading for, as the NetEase client's drop-down offers it: whole search
    /// words, then singers, songs and albums.</summary>
    public async Task<SearchSuggestions> SuggestAsync(string query, CancellationToken ct = default)
    {
        var words = new List<string>();
        try
        {
            var k = Ok(await Client.RequestAsync("/api/search/suggest/keyword", new() { ["s"] = query }, NcmClient.Crypto.Weapi, ct));
            words.AddRange(k.Obj("result").List("allMatch").Select(o => o.Str("keyword")).Where(x => x.Length > 0));
        }
        catch (NcmException) { }
        var w = Ok(await Client.RequestAsync("/api/search/suggest/web", new() { ["s"] = query }, NcmClient.Crypto.Weapi, ct)).Obj("result");
        var artists = w.List("artists").Select(a => new ArtistInfo(a.Str("id"), a.Str("name"),
            Art.Https(a.Str("picUrl").Length > 0 ? a.Str("picUrl") : a.Str("img1v1Url")), [], 0, 0)).ToList();
        var songs = w.List("songs").Select(o => (Id: o.Str("id"), Title: o.Str("name"),
            Artist: string.Join(" / ", o.List("artists").Select(a => a.Str("name"))))).ToList();
        var albums = w.List("albums").Select(o => new Album(o.Str("id"), o.Str("name"), "", 0, 0)).ToList();

        var albumArtists = w.List("albums").Select(o => o.Obj("artist").Str("name")).ToList();
        return new SearchSuggestions(words.Distinct().Take(6).ToList(), artists, songs.Select(x => new SuggestedSong(x.Id, x.Title, x.Artist)).ToList(),
            albums.Select((a, i) => new SuggestedAlbum(a.Id, a.Name, i < albumArtists.Count ? albumArtists[i] : "")).ToList());
    }

    public async Task<IReadOnlyList<Song>> DailySongsAsync(CancellationToken ct = default) =>
        Ok(await Client.RequestAsync("/api/v3/discovery/recommend/songs", [], NcmClient.Crypto.Weapi, ct))
            .Obj("data").List("dailySongs").Select(ParseSong).ToList();

    public async Task<IReadOnlyList<Playlist>> PlaylistsAsync(string userId, CancellationToken ct = default)
    {
        var body = Ok(await Client.RequestAsync("/api/user/playlist", new()
        {
            ["uid"] = userId, ["limit"] = 100, ["offset"] = 0, ["includeVideo"] = true,
        }, NcmClient.Crypto.Weapi, ct));
        return body.List("playlist").Select(o => new Playlist(o.Str("id"), o.Str("name"), Art.Https(o.Str("coverImgUrl")),
            o.Int("trackCount"), o.Obj("creator").Str("userId") == userId)).ToList();
    }

    /// <summary>One song by id, whole (a suggestion only names it).</summary>
    public async Task<Song?> SongAsync(string id, CancellationToken ct = default) =>
        Ok(await Client.RequestAsync("/api/v3/song/detail", new() { ["c"] = $"[{{\"id\":{id}}}]" }, ct: ct)).List("songs").Select(ParseSong).FirstOrDefault();

    public async Task<IReadOnlyList<Song>> PlaylistTracksAsync(string id, CancellationToken ct = default)
    {
        var detail = Ok(await Client.RequestAsync("/api/v6/playlist/detail", new() { ["id"] = id, ["n"] = 100_000, ["s"] = 8 }, ct: ct));
        var ids = detail.Obj("playlist").List("trackIds").Take(1000).Select(t => t.Long("id")).ToList();
        var output = new List<Song>();
        for (var start = 0; start < ids.Count; start += 500)
        {
            var c = "[" + string.Join(",", ids.Skip(start).Take(500).Select(i => $"{{\"id\":{i}}}")) + "]";
            output.AddRange(Ok(await Client.RequestAsync("/api/v3/song/detail", new() { ["c"] = c }, ct: ct)).List("songs").Select(ParseSong));
        }
        return output;
    }

    /// <summary>The ids of every song in a playlist (PlatformSync.swift).</summary>
    public async Task<HashSet<string>> PlaylistTrackIdsAsync(string id, CancellationToken ct = default) =>
        Ok(await Client.RequestAsync("/api/v6/playlist/detail", new() { ["id"] = id, ["n"] = 100_000, ["s"] = 8 }, ct: ct))
            .Obj("playlist").List("trackIds").Select(t => t.Long("id").ToString(System.Globalization.CultureInfo.InvariantCulture)).ToHashSet();

    /// <summary>Songs into one of the user's playlists or out of it. 512 asks for the ids twice over, as the clients send them.</summary>
    public async Task SetInPlaylistAsync(string id, IReadOnlyList<string> songs, bool add, CancellationToken ct = default)
    {
        if (songs.Count == 0) return;
        Task<JsonObject> Send(IEnumerable<string> ids) => Client.RequestAsync("/api/playlist/manipulate/tracks", new()
        {
            ["op"] = add ? "add" : "del", ["pid"] = id, ["trackIds"] = "[" + string.Join(",", ids) + "]", ["imme"] = "true",
        }, ct: ct);
        var first = await Send(songs);
        Ok(first.Int("code") == 512 ? await Send(songs.Concat(songs)) : first);
    }

    public async Task RenamePlaylistAsync(string id, string name, CancellationToken ct = default) =>
        Ok(await Client.RequestAsync("/api/playlist/update/name", new() { ["id"] = id, ["name"] = name }, ct: ct));

    public async Task DeletePlaylistAsync(string id, CancellationToken ct = default) =>
        Ok(await Client.RequestAsync("/api/playlist/remove", new() { ["ids"] = $"[{id}]" }, NcmClient.Crypto.Weapi, ct));

    /// <summary>The signed-in user's daily playlists, topped up with the general picks when there are few.</summary>
    public async Task<IReadOnlyList<Playlist>> RecommendedPlaylistsAsync(CancellationToken ct = default)
    {
        List<Playlist> output = [];
        try
        {
            var body = Ok(await Client.RequestAsync("/api/v1/discovery/recommend/resource", [], NcmClient.Crypto.Weapi, ct));
            output = body.List("recommend").Select(o => new Playlist(o.Str("id"), o.Str("name"), Art.Https(o.Str("picUrl")),
                o.Int("trackcount", o.Int("trackCount")), false)).ToList();
        }
        catch (NcmException) { }
        if (output.Count >= 30) return output.Take(30).ToList();
        if (output.Count == 0) return await PersonalizedPlaylistsAsync(ct);
        try
        {
            foreach (var p in await PersonalizedPlaylistsAsync(ct)) if (output.All(o => o.Id != p.Id)) output.Add(p);
        }
        catch (NcmException) { }
        return output.Take(30).ToList();
    }

    public async Task<IReadOnlyList<Playlist>> PersonalizedPlaylistsAsync(CancellationToken ct = default)
    {
        var body = Ok(await Client.RequestAsync("/api/personalized/playlist", new() { ["limit"] = 30, ["total"] = true, ["n"] = 1000 },
            NcmClient.Crypto.Weapi, ct));
        return body.List("result").Select(o => new Playlist(o.Str("id"), o.Str("name"), Art.Https(o.Str("picUrl")),
            o.Int("trackCount"), false)).ToList();
    }

    /// <summary>换一批's other source: what is hot, a page at <paramref name="offset"/>.</summary>
    public async Task<IReadOnlyList<Playlist>> HotPlaylistsAsync(int offset, CancellationToken ct = default)
    {
        var body = Ok(await Client.RequestAsync("/api/playlist/list", new()
        {
            ["cat"] = "全部", ["order"] = "hot", ["limit"] = 30, ["offset"] = offset, ["total"] = true,
        }, NcmClient.Crypto.Weapi, ct));
        return body.List("playlists").Select(o => new Playlist(o.Str("id"), o.Str("name"), Art.Https(o.Str("coverImgUrl")),
            o.Int("trackCount"), false)).ToList();
    }

    // Artists and albums (apple/GluSpot/Net/Artists.swift)

    public async Task<(ArtistInfo Info, IReadOnlyList<Song> Hot)> ArtistAsync(string id, CancellationToken ct = default)
    {
        var b = Ok(await Client.RequestAsync($"/api/v1/artist/{id}", [], NcmClient.Crypto.Weapi, ct));
        var a = b.Obj("artist");
        var info = new ArtistInfo(a.Str("id"), a.Str("name"), Art.Https(a.Str("picUrl").Length > 0 ? a.Str("picUrl") : a.Str("img1v1Url")),
            a["alias"] is JsonArray al ? al.Select(x => x?.ToString() ?? "").Where(x => x.Length > 0).ToList() : [],
            a.Int("musicSize"), a.Int("albumSize"));
        return (info, b.List("hotSongs").Select(ParseSong).ToList());
    }

    /// <summary>The header's wide picture and the roles under the name (apple Artists.swift artistHead).</summary>
    public async Task<ArtistHead> ArtistHeadAsync(string id, CancellationToken ct = default)
    {
        var d = Ok(await Client.RequestAsync("/api/artist/head/info/get", new() { ["id"] = id }, ct: ct)).Obj("data");
        var a = d.Obj("artist");
        var roles = d.Obj("identify").Str("imageDesc").Split(['、', ',', '，'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList();
        return new ArtistHead(Art.Https(a.Str("cover").Length > 0 ? a.Str("cover") : a.Str("avatar")), roles);
    }

    /// <summary>A page of the artist's videos, newest first.</summary>
    public async Task<(IReadOnlyList<Mv> Mvs, bool More)> ArtistMvsAsync(string id, int offset, CancellationToken ct = default)
    {
        var b = Ok(await Client.RequestAsync("/api/artist/mvs", new() { ["artistId"] = id, ["limit"] = 50, ["offset"] = offset, ["total"] = true }, NcmClient.Crypto.Weapi, ct));
        var mvs = b.List("mvs").Select(o => new Mv(o.Str("id"), o.Str("name"),
            Art.Https(o.Str("imgurl16v9").Length > 0 ? o.Str("imgurl16v9") : o.Str("imgurl")), o.Int("duration"))).ToList();
        return (mvs, b["hasMore"]?.GetValue<bool>() ?? false);
    }

    /// <summary>An MP4 at most 1080 high; the address expires.</summary>
    public async Task<string?> MvUrlAsync(string id, CancellationToken ct = default)
    {
        try
        {
            var url = Ok(await Client.RequestAsync("/api/song/enhance/play/mv/url", new() { ["id"] = id, ["r"] = 1080 }, NcmClient.Crypto.Weapi, ct)).Obj("data").Str("url");
            return url.Length > 0 ? Art.Https(url) : null;
        }
        catch (NcmException) { return null; }
    }

    public async Task<IReadOnlyList<Album>> ArtistAlbumsAsync(string id, CancellationToken ct = default) =>
        Ok(await Client.RequestAsync($"/api/artist/albums/{id}", new() { ["limit"] = 30, ["offset"] = 0, ["total"] = true }, NcmClient.Crypto.Weapi, ct))
            .List("hotAlbums").Select(o => new Album(o.Str("id"), o.Str("name"), Art.Https(o.Str("picUrl")), o.Long("publishTime"), o.Int("size"))).ToList();

    /// <summary>The short bio, then its sections.</summary>
    public async Task<string> ArtistIntroAsync(string id, CancellationToken ct = default)
    {
        var b = Ok(await Client.RequestAsync("/api/artist/introduction", new() { ["id"] = id }, NcmClient.Crypto.Weapi, ct));
        var parts = new[] { b.Str("briefDesc") }.Concat(b.List("introduction").Select(o => (o.Str("ti").Length == 0 ? "" : $"【{o.Str("ti")}】{Environment.NewLine}") + o.Str("txt")));
        var gap = Environment.NewLine + Environment.NewLine;
        return string.Join(gap, parts.Where(x => x.Trim().Length > 0));
    }

    /// <summary>An album's songs; a song without its own cover takes the album's.</summary>
    public async Task<(Album Album, IReadOnlyList<Song> Songs)> AlbumAsync(string id, CancellationToken ct = default)
    {
        var b = Ok(await Client.RequestAsync($"/api/v1/album/{id}", [], NcmClient.Crypto.Weapi, ct));
        var a = b.Obj("album");
        var art = Art.Https(a.Str("picUrl"));
        var album = new Album(a.Str("id"), a.Str("name"), art, a.Long("publishTime"), a.Int("size"));
        return (album, b.List("songs").Select(ParseSong).Select(s => s.ArtworkUrl.Length == 0 ? s with { ArtworkUrl = art } : s).ToList());
    }

    /// <summary>NetEase's artist chart: 1 华语, 2 欧美, 3 韩国, 4 日本.</summary>
    public async Task<IReadOnlyList<GluSpot.Core.Library.ChartArtist>> ArtistChartAsync(int region, CancellationToken ct = default) =>
        Ok(await Client.RequestAsync("/api/toplist/artist", new() { ["type"] = region, ["limit"] = 100, ["offset"] = 0, ["total"] = true }, NcmClient.Crypto.Weapi, ct))
            .Obj("list").List("artists").Select((a, i) => new GluSpot.Core.Library.ChartArtist(a.Str("id"), a.Str("name"),
                a.Str("picUrl").Length > 0 ? a.Str("picUrl") : a.Str("img1v1Url"), i + 1, a.Int("lastRank", -1) + 1)).ToList();

    /// <summary>The NetEase copy of a song another platform named (a chart's or a search's QQ, Apple Music or 酷狗 entry),
    /// or null when NetEase has none: one of the same singers, and the same title (or one holding the other) with the
    /// length. A title and length alone found covers: 周杰伦's 搁浅, which NetEase does not carry, played as a cover by
    /// someone else.</summary>
    /// <remarks>LyricService.neteaseTwin on the Mac and iOS (Android's rule): the first ten hits for the title and the
    /// singers, one of the same singers, and more than 2 of <see cref="GluSpot.Core.Library.Charts.Score"/>'s 4.</remarks>
    public async Task<Song?> MatchAsync(Song song, CancellationToken ct = default)
    {
        var found = await SearchAsync(string.Join(" ", new[] { song.Title, song.Artist }.Where(s => s.Length > 0)), ct);
        Song? best = null;
        var top = 2;
        // Stricter than the Mac's sameArtist: a fan account (田馥甄的小迷妹) or another version (稻香(治愈版)) is not it.
        foreach (var h in found.Take(10).Where(h => GluSpot.Core.Library.TrackMatch.SameSinger(song.Artist, h.Artist)
                                                     && GluSpot.Core.Library.TrackMatch.SameVersion(song.Title, h.Title)))
        {
            var s = GluSpot.Core.Library.Charts.Score(h, song.Title, song.Artist, song.DurationMs);
            if (s > top) { best = h; top = s; }
        }
        return best;
    }

    /// <summary>私人漫游 (网易云漫游) in one of NetEase's styles; a style the service does not answer falls back to the default.</summary>
    public async Task<IReadOnlyList<Song>> PersonalFmAsync(GluSpot.Core.Library.RoamMode? mode = null, CancellationToken ct = default)
    {
        if (mode is { Mode: not "DEFAULT" } m)
        {
            var data = new JsonObject { ["mode"] = m.Mode, ["limit"] = 3 };
            if (m.Sub.Length > 0) data["subMode"] = m.Sub;
            try
            {
                var songs = Ok(await Client.RequestAsync("/api/v1/radio/get", data, NcmClient.Crypto.Weapi, ct)).List("data").Select(ParseSong).ToList();
                if (songs.Count > 0) return songs;
            }
            catch (NcmException) { }
        }
        return Ok(await Client.RequestAsync("/api/v1/radio/get", [], NcmClient.Crypto.Weapi, ct)).List("data").Select(ParseSong).ToList();
    }

    // 私人 DJ: the official 9.6.05 Android client's profile on interface3, only for these two calls.

    private static readonly Dictionary<string, string> DjProfile = new() { ["os"] = "android", ["appver"] = "9.6.05", ["versioncode"] = "9006005" };

    private async Task<JsonObject> DjAsync(string uri, JsonObject data, CancellationToken ct) =>
        Ok(await Client.RequestAsync(uri, data, NcmClient.Crypto.Eapi, ct, DjProfile, "https://interface3.music.163.com"));

    public async Task<IReadOnlyList<GluSpot.Core.Library.DjVoice>> DjVoicesAsync(CancellationToken ct = default) =>
        (await DjAsync("/api/aidj/audio/timbre/get", [], ct)).Obj("data").List("timbreOptionsInfos")
            // Mode-bound celebrity voices do not belong to default personal FM.
            .Where(o => o.Str("bindingMode").Length == 0)
            .Select(o => (o, key: o.Str("timbreKey")))
            .Where(x => x.key.Length is > 0 and <= 128 && x.key.All(c => char.IsAscii(c) && (char.IsLetterOrDigit(c) || c is '_' or '-')))
            .Select(x => new GluSpot.Core.Library.DjVoice(x.key, x.o.Str("name").Trim(), x.o["defaultAudio"] is JsonValue v && v.TryGetValue(out bool b) && b, Art.Https(x.o.Str("playUrl"))))
            .ToList();

    public async Task<IReadOnlyList<Song>> PersonalDjAsync(string voice, CancellationToken ct = default)
    {
        var ext = new JsonObject { ["noAidjToAidj"] = false, ["lastRequestTimestamp"] = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(), ["listenedTs"] = false, ["manualedTimbre"] = true };
        var body = await DjAsync("/api/aidj/content/rcmd/info", new JsonObject { ["extInfo"] = ext.ToJsonString(), ["timbreKey"] = voice }, ct);
        return GluSpot.Core.Library.Dj.Batch(body.Obj("data").List("aiDjResources").ToList());
    }

    public async Task<HashSet<string>> LikedIdsAsync(string userId, CancellationToken ct = default)
    {
        var body = Ok(await Client.RequestAsync("/api/song/like/get", new() { ["uid"] = userId }, ct: ct));
        return (body["ids"] as JsonArray ?? []).OfType<JsonValue>()
            .Select(v => v.TryGetValue(out long l) ? l.ToString(System.Globalization.CultureInfo.InvariantCulture) : v.ToString())
            .ToHashSet();
    }

    public async Task LikeAsync(string id, bool on, CancellationToken ct = default) =>
        Ok(await Client.RequestAsync("/api/radio/like", new()
        {
            ["alg"] = "itembased", ["trackId"] = id, ["like"] = on, ["time"] = "3",
        }, NcmClient.Crypto.Weapi, ct));

    // Playing

    /// <summary>The level request over weapi, then eapi, then the older bitrate request.</summary>
    public async Task<AudioStream> StreamAsync(string id, string level = "exhigh", CancellationToken ct = default)
    {
        foreach (var crypto in new[] { NcmClient.Crypto.Weapi, NcmClient.Crypto.Eapi })
        {
            JsonObject? body = null;
            try
            {
                body = await Client.RequestAsync("/api/song/enhance/player/url/v1",
                    new() { ["ids"] = $"[{id}]", ["level"] = level, ["encodeType"] = "flac" }, crypto, ct);
            }
            catch (NcmException) { }
            if (StreamRow(body?.List("data").FirstOrDefault(), level) is { } s) return s;
        }
        JsonObject? older = null;
        try
        {
            older = await Client.RequestAsync("/api/song/enhance/player/url",
                new() { ["ids"] = $"[\"{id}\"]", ["br"] = Bitrate(level) }, ct: ct);
        }
        catch (NcmException) { }
        if (StreamRow(older?.List("data").FirstOrDefault(), level) is { } row)
        {
            var named = row.Type.Equals("flac", StringComparison.OrdinalIgnoreCase) ? "lossless"
                : row.Bitrate >= 320_000 ? "exhigh" : row.Bitrate >= 192_000 ? "higher" : "standard";
            return row with { Level = named };
        }
        throw new NcmException("not_playable", "平台未授权可播放地址");
    }

    internal static int Bitrate(string level) => level switch
    {
        "standard" => 128_000,
        "higher" => 192_000,
        "exhigh" => 320_000,
        _ => 999_000,
    };

    internal static AudioStream? StreamRow(JsonObject? row, string asked)
    {
        if (row is null) return null;
        if (!Uri.TryCreate(Art.Https(row.Str("url")), UriKind.Absolute, out var url)) return null;
        var level = row.Str("level");
        return new AudioStream(url, level.Length == 0 ? asked : level, row.Int("br"), row.Str("type"), row.Present("freeTrialInfo"));
    }

    /// <summary>The newer lyric request, filled in from the older one where it lacks lines or a translation.</summary>
    public async Task<LyricSource> LyricsAsync(string id, CancellationToken ct = default)
    {
        static string Text(JsonObject? o, string key) => o.Obj(key).Str("lyric");
        JsonObject? newer = null, older = null;
        try
        {
            newer = await Client.RequestAsync("/api/song/lyric/v1", new()
            {
                ["id"] = id, ["cp"] = false, ["tv"] = 0, ["lv"] = 0, ["rv"] = 0, ["kv"] = 0, ["yv"] = 0, ["ytv"] = 0, ["yrv"] = 0,
            }, ct: ct);
        }
        catch (NcmException) { }
        if (Text(newer, "lrc").Length == 0 || Text(newer, "tlyric").Length == 0)
        {
            try
            {
                older = await Client.RequestAsync("/api/song/lyric", new()
                {
                    ["id"] = id, ["tv"] = -1, ["lv"] = -1, ["rv"] = -1, ["kv"] = -1, ["_nmclfl"] = 1,
                }, ct: ct);
            }
            catch (NcmException) { }
        }
        string Merged(string key) { var t = Text(newer, key); return t.Length == 0 ? Text(older, key) : t; }
        var word = Merged("ytlrc");
        return new LyricSource(Merged("yrc"), Merged("lrc"), word.Length == 0 ? Merged("tlyric") : word);
    }

    /// <summary>The song's moving cover (a short looping video, signed in), or null (apple Dj.swift dynamicCover).</summary>
    public async Task<string?> DynamicCoverAsync(string id, CancellationToken ct = default)
    {
        if (!long.TryParse(id, out var n)) return null;
        try
        {
            var b = await Client.RequestAsync("/api/songplay/dynamic-cover", new() { ["songId"] = n }, ct: ct);
            if (b.Int("code") != 200) return null;
            var d = b.Obj("data");
            var url = d.Str("videoPlayUrl").Length > 0 ? d.Str("videoPlayUrl") : d.Str("url");
            return url.Length > 0 ? Art.Https(url) : null;
        }
        catch (NcmException) { return null; }
    }

    /// <summary>NetEase's own chorus start (ms), or null.</summary>
    public async Task<int?> ChorusStartMsAsync(string id, CancellationToken ct = default)
    {
        try
        {
            var body = await Client.PlainPostAsync("https://music.163.com/api/song/chorus", new Dictionary<string, string> { ["ids"] = $"[{id}]" }, ct);
            var start = body.List("chorus").FirstOrDefault().Int("startTime", -1);
            return start > 0 ? start : null;
        }
        catch (NcmException) { return null; }
    }

    public static Song ParseSong(JsonObject o)
    {
        var artists = o["ar"] is JsonArray ? o.List("ar") : o.List("artists");
        var album = o["al"] is JsonObject ? o.Obj("al") : o.Obj("album");
        bool? playable = o["privilege"] is JsonObject p ? p.Int("st") >= 0 && p.Int("pl") > 0 : null;
        return new Song(
            o.Str("id"), o.Str("name"), string.Join(" / ", artists.Select(a => a.Str("name"))),
            album.Str("name"), Art.Https(album.Str("picUrl")),
            o.Present("dt") ? o.Int("dt") : o.Int("duration"), playable,
            artists.FirstOrDefault()?.Str("id") ?? "", album.Str("id"));
    }
}
