using System.Text.Json.Nodes;
using GluSpot.Core.Library;

namespace GluSpot.Core.Net;

/// <summary>Reads another service's playlist from the page anyone with its share link can open (the phone's
/// PlaylistImport.link): no account of that service, no audio, only what the songs are called. 汽水, 网易云, QQ 音乐,
/// 酷狗 and 酷我; Apple Music and Spotify go through a file export (CSV) instead.</summary>
public static class ImportSources
{
    private static readonly HttpClient Http = new(new HttpClientHandler { AllowAutoRedirect = true }) { Timeout = TimeSpan.FromSeconds(20) };
    private const string Agent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";

    private static async Task<(string Url, string Body)> OpenAsync(string url, CancellationToken ct, string? referer = null)
    {
        using var r = new HttpRequestMessage(HttpMethod.Get, url);
        r.Headers.TryAddWithoutValidation("User-Agent", Agent);
        if (referer is not null) r.Headers.TryAddWithoutValidation("Referer", referer);
        using var resp = await Http.SendAsync(r, ct);
        return (resp.RequestMessage?.RequestUri?.ToString() ?? url, await resp.Content.ReadAsStringAsync(ct));
    }

    private static JsonNode? Json(string s)
    {
        try { return JsonNode.Parse(s); }
        catch (System.Text.Json.JsonException) { return null; }
    }

    private static string Need(string? id) =>
        id ?? throw new NcmException("import", "链接里没有歌单编号，请复制歌单的分享链接（不是单曲或歌手的）");

    public static async Task<ImportedList> LinkAsync(string url, NeteaseApi api, CancellationToken ct = default)
    {
        var platform = PlaylistImport.Platform(url) ?? throw new NcmException("import", "不认识这个链接");
        var real = PlaylistImport.IsShort(url) ? (await OpenAsync(url, ct)).Url : url;
        var list = platform switch
        {
            "汽水音乐" => await SodaAsync(real, ct),
            "网易云音乐" => await NeteaseAsync(real, api, ct),
            "QQ 音乐" => await QqAsync(real, ct),
            "酷狗音乐" => await KugouAsync(real, ct),
            _ => await KuwoAsync(real, ct),
        };
        if (list.Songs.Count == 0) throw new NcmException("import", "这个歌单是空的，或者读不到");
        return list with { Url = url };
    }

    private static async Task<ImportedList> NeteaseAsync(string url, NeteaseApi api, CancellationToken ct)
    {
        var pid = Need(PlaylistImport.Id(url, @"playlist[^\d]*?[?&/]id=(\d+)", @"playlist/(\d+)", @"[?&]id=(\d+)"));
        var p = Json((await OpenAsync($"https://music.163.com/api/v6/playlist/detail?id={pid}&n=1", ct, "https://music.163.com/")).Body).Obj("playlist");
        var songs = await api.PlaylistTracksAsync(pid, ct);
        var name = p.Str("name");
        return new ImportedList(name.Length > 0 ? name : "网易云歌单", "网易云音乐", songs, songs.Count);
    }

    private static async Task<ImportedList> QqAsync(string url, CancellationToken ct)
    {
        var pid = Need(PlaylistImport.Id(url, @"playlist/(\d+)", @"playsquare/(\d+)", @"[?&](?:id|disstid|tid)=(\d+)"));
        var body = (await OpenAsync($"https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&format=json&disstid={pid}", ct, "https://y.qq.com/")).Body;
        var c = Json(body).List("cdlist").FirstOrDefault() ?? throw new NcmException("import", "这个 QQ 音乐歌单读不到，可能是私密的");
        var songs = c.List("songlist").Select(ChartSources.QqSong).OfType<Song>().ToList();
        return new ImportedList(c.Str("dissname"), "QQ 音乐", songs, Math.Max(c.Int("songnum"), songs.Count));
    }

    private static async Task<ImportedList> KugouAsync(string url, CancellationToken ct)
    {
        var pid = Need(PlaylistImport.Id(url, @"special/single/(\d+)", @"plist/list/(\d+)", @"[?&]specialid=(\d+)"));
        var songs = new List<Song>();
        var total = 0;
        for (var n = 1; n <= 20; n++)
        {
            var d = Json((await OpenAsync($"http://mobilecdn.kugou.com/api/v3/special/song?specialid={pid}&page={n}&pagesize=100&version=9108&area_code=1&plat=0", ct)).Body).Obj("data");
            var page = d.List("info").ToList();
            total = d.Int("total");
            foreach (var s in page)
            {
                var f = s.Str("filename");
                var dash = f.IndexOf(" - ", StringComparison.Ordinal);
                songs.Add(PlaylistImport.Track(songs.Count, dash > 0 ? f[(dash + 3)..] : f, dash > 0 ? f[..dash].Replace("、", " / ") : "", "", s.Int("duration") * 1000));
            }
            if (page.Count == 0 || songs.Count >= total) break;
        }
        return new ImportedList("酷狗歌单", "酷狗音乐", songs, Math.Max(total, songs.Count));
    }

    private static async Task<ImportedList> KuwoAsync(string url, CancellationToken ct)
    {
        var pid = Need(PlaylistImport.Id(url, @"playlist_detail/(\d+)", @"playlist/(\d+)", @"[?&](?:pid|id)=(\d+)"));
        var songs = new List<Song>();
        var name = "";
        var total = 0;
        for (var n = 1; n <= 20; n++)
        {
            var d = Json((await OpenAsync($"https://m.kuwo.cn/newh5app/wapi/api/www/playlist/playListInfo?pid={pid}&pn={n}&rn=100", ct)).Body).Obj("data");
            if (d.Count == 0) break;
            name = d.Str("name");
            total = d.Int("total");
            var page = d.List("musicList").ToList();
            foreach (var s in page)
                songs.Add(PlaylistImport.Track(songs.Count, s.Str("name"), s.Str("artist").Replace("&", " / "), s.Str("album"), s.Int("duration") * 1000, s.Str("pic")));
            if (page.Count == 0 || songs.Count >= total) break;
        }
        return new ImportedList(name.Length > 0 ? name : "酷我歌单", "酷我音乐", songs, Math.Max(total, songs.Count));
    }

    /// <summary>汽水音乐: the share page lists the first songs, the page's own list call the rest.</summary>
    private static async Task<ImportedList> SodaAsync(string url, CancellationToken ct)
    {
        var pid = Need(PlaylistImport.Id(url, @"[?&]playlist_id=(\d+)"));
        static string Art(JsonObject album)
        {
            var u = album.Obj("url_cover");
            var host = (u["urls"] as JsonArray)?.FirstOrDefault()?.GetValue<string>() ?? "";
            var uri = u.Str("uri");
            return host.Length == 0 || uri.Length == 0 ? "" : $"{host}{uri}~{u.Str("template_prefix")}-crop-center:400:400.jpg";
        }
        var keys = new List<string>();
        var found = new Dictionary<string, JsonObject>();
        void Take(JsonObject m)
        {
            var e = m.Obj("entity");
            var t = e.Obj("track_wrapper")["track"] is JsonObject w ? w : e.Obj("track");
            var id = m.Str("id");
            if (t.Str("name").Length == 0 || found.ContainsKey(id)) return;
            keys.Add(id);
            found[id] = t;
        }
        var body = (await OpenAsync($"https://music.douyin.com/qishui/share/playlist?playlist_id={pid}", ct)).Body;
        var mark = body.IndexOf("_ROUTER_DATA", StringComparison.Ordinal);
        var start = mark < 0 ? -1 : body.IndexOf('{', mark);
        if (start < 0) throw new NcmException("import", "汽水的分享页没有返回歌单");
        var page = Json(FirstObject(body[start..])).Obj("loaderData").Obj("playlist_page");
        var info = page.Obj("playlistInfo");
        var total = info.Int("count_tracks");
        foreach (var m in page.List("medias")) Take(m);
        if (keys.Count < total)
        {
            var cursor = "0";
            for (var i = 0; i < 40; i++)
            {
                var d = Json((await OpenAsync($"https://beta-luna.douyin.com/luna/playlist/detail?playlist_id={pid}&cursor={cursor}&count=100", ct)).Body);
                if (d is null) break;
                foreach (var m in d.List("media_resources")) Take(m);
                var next = d.Str("next_cursor");
                if (d["has_more"]?.GetValue<bool>() != true || next.Length == 0 || next == cursor) break;
                cursor = next;
            }
        }
        var songs = keys.Select((k, i) =>
        {
            var t = found[k];
            return PlaylistImport.Track(i, t.Str("name"), string.Join(" / ", t.List("artists").Select(a => a.Str("name"))), t.Obj("album").Str("name"), t.Int("duration"), Art(t.Obj("album")));
        }).ToList();
        var title = info.Str("title");
        return new ImportedList(title.Length > 0 ? title : "汽水歌单", "汽水音乐", songs, Math.Max(total, songs.Count));
    }

    /// <summary>The first whole JSON object at the start of <paramref name="s"/> (the page goes on after it).</summary>
    public static string FirstObject(string s)
    {
        int depth = 0;
        bool quoted = false, escaped = false;
        for (var i = 0; i < s.Length; i++)
        {
            var c = s[i];
            if (quoted)
            {
                if (escaped) escaped = false;
                else if (c == '\\') escaped = true;
                else if (c == '"') quoted = false;
                continue;
            }
            if (c == '"') quoted = true;
            else if (c == '{') depth++;
            else if (c == '}' && --depth == 0) return s[..(i + 1)];
        }
        return "{}";
    }
}
