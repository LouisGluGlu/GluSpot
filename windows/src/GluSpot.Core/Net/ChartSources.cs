using System.Net.Http.Json;
using System.Text;
using System.Text.Json.Nodes;
using GluSpot.Core.Library;

namespace GluSpot.Core.Net;

/// <summary>The charts of the platforms that need no account (MoreSearch's qqTop / kugouTop / qqSingers /
/// kugouSingers). A platform that does not answer gives an empty list: the others still make the chart.</summary>
public static class ChartSources
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(12) };

    private static async Task<JsonNode?> MusicuAsync(string module, string method, JsonObject param, CancellationToken ct)
    {
        try
        {
            var body = new JsonObject
            {
                ["comm"] = new JsonObject { ["ct"] = 24, ["cv"] = 0 },
                ["s"] = new JsonObject { ["module"] = module, ["method"] = method, ["param"] = param },
            };
            using var r = new HttpRequestMessage(HttpMethod.Post, "https://u.y.qq.com/cgi-bin/musicu.fcg")
            {
                Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json"),
            };
            r.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0");
            r.Headers.TryAddWithoutValidation("Referer", "https://y.qq.com/");
            using var resp = await Http.SendAsync(r, ct);
            if (!resp.IsSuccessStatusCode) return null;
            return JsonNode.Parse(await resp.Content.ReadAsStringAsync(ct)).Obj("s").Obj("data");
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException) { return null; }
    }

    private static async Task<JsonNode?> GetAsync(string url, CancellationToken ct)
    {
        try
        {
            using var r = new HttpRequestMessage(HttpMethod.Get, url);
            r.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) GluSpot");
            using var resp = await Http.SendAsync(r, ct);
            if (!resp.IsSuccessStatusCode) return null;
            return JsonNode.Parse(await resp.Content.ReadAsStringAsync(ct));
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException) { return null; }
    }

    /// <summary>A song from the shapes QQ returns (QqSong.song); its id is "qq:mid:media:number".</summary>
    public static Song? QqSong(JsonObject raw)
    {
        var o = raw["songInfo"] as JsonObject ?? raw;
        string First(params string[] keys) => keys.Select(k => o.Str(k)).FirstOrDefault(v => v.Length > 0) ?? "";
        var mid = First("mid", "songmid");
        if (mid.Length == 0) return null;
        var file = o.Obj("file").Str("media_mid");
        var media = file.Length > 0 ? file : First("media_mid", "strMediaMid");
        var album = o.Obj("album");
        var albumMid = album.Str("mid").Length > 0 ? album.Str("mid") : o.Str("albummid");
        return new Song($"qq:{mid}:{media}:{First("id", "songid")}", First("name", "songname", "title"),
            string.Join(" / ", o.List("singer").Select(s => s.Str("name"))),
            album.Str("name").Length > 0 ? album.Str("name") : o.Str("albumname"),
            albumMid.Length == 0 ? "" : $"https://y.gtimg.cn/music/photo_new/T002R800x800M000{albumMid}.jpg",
            o.Int("interval") * 1000);
    }

    /// <summary>A QQ 音乐 巅峰榜, its top 100.</summary>
    public static async Task<IReadOnlyList<Song>> QqTopAsync(int id, CancellationToken ct = default) =>
        (await MusicuAsync("musicToplist.ToplistInfoServer", "GetDetail", new JsonObject { ["topid"] = id, ["offset"] = 0, ["num"] = 100 }, ct))
            .List("songInfoList").Select(QqSong).OfType<Song>().ToList();

    /// <summary>A 酷狗 chart; its entries are "singer - title".</summary>
    public static async Task<IReadOnlyList<Song>> KugouTopAsync(int id, CancellationToken ct = default)
    {
        var d = await GetAsync($"http://mobilecdn.kugou.com/api/v3/rank/song?rankid={id}&page=1&pagesize=100&version=9108&plat=0", ct);
        return d.Obj("data").List("info").Where(x => x.Str("hash").Length > 0).Select(x =>
        {
            var parts = x.Str("filename").Split(" - ");
            var singer = parts.Length > 1 ? parts[0] : x.List("authors").FirstOrDefault()?.Str("author_name") ?? "";
            var title = x.Str("songname").Length > 0 ? x.Str("songname") : string.Join(" - ", parts.Skip(1));
            var art = x.Str("album_sizable_cover").Length > 0 ? x.Str("album_sizable_cover") : x.Obj("trans_param").Str("union_cover");
            return new Song("kg:" + x.Str("hash"), title, singer.Replace("、", " / "), x.Str("remark"),
                Charts.Https(art.Replace("{size}", "400")), x.Int("duration") * 1000);
        }).ToList();
    }

    /// <summary>QQ's singers, hottest first; 华语 is 港台 and 内地 (areas 0 and 1) out of every region's list.</summary>
    public static async Task<IReadOnlyList<ChartArtist>> QqSingersAsync(int region, CancellationToken ct = default)
    {
        var area = region switch { 2 => 5, 3 => 3, 4 => 4, _ => -100 };
        var all = new List<JsonObject>();
        for (var page = 0; page < (region == 1 ? 3 : 2); page++)
        {
            var d = await MusicuAsync("music.musichallSinger.SingerList", "GetSingerListIndex", new JsonObject
            {
                ["area"] = area, ["sex"] = -100, ["genre"] = -100, ["index"] = -100, ["sin"] = page * 80, ["cur_page"] = page + 1,
            }, ct);
            all.AddRange(d.List("singerlist"));
        }
        return all.Where(a => region != 1 || a.Int("area_id") is 0 or 1).Take(100)
            .Select((a, i) => new ChartArtist("", a.Str("singer_name"), Charts.Https(a.Str("singer_pic")), i + 1, 0)).ToList();
    }

    public static async Task<IReadOnlyList<ChartArtist>> KugouSingersAsync(int region, CancellationToken ct = default)
    {
        var type = region switch { 2 => 2, 3 => 3, 4 => 5, _ => 1 };
        var d = await GetAsync($"http://mobilecdn.kugou.com/api/v5/singer/list?version=9108&showtype=1&plat=0&sextype=0&sort=1&pagesize=100&type={type}&page=1&musician=0", ct);
        return d.Obj("data").List("info")
            .Select((a, i) => new ChartArtist("", a.Str("singername"), Charts.Https(a.Str("imgurl").Replace("{size}", "400")), i + 1, 0)).ToList();
    }
}
