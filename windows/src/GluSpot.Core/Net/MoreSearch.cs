using System.Text.Json.Nodes;
using GluSpot.Core.Library;

namespace GluSpot.Core.Net;

/// <summary>Search beyond NetEase (MoreSearch.swift): Apple Music and 酷狗 need no account, and every platform's results
/// are merged into one list, a row per song with the platforms that have it. Apple Music and 酷狗 songs ("am:" and
/// "kg:") only find a song: they play as the same song on a platform that plays (PlaybackService.ResolveAsync).</summary>
public static class MoreSearch
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(12) };

    public sealed record Row(Song Song, string[] Platforms);

    public static readonly IReadOnlyList<string> Order = ["netease", "qq", "apple", "kugou"];

    public static bool IsSearchOnly(string id) =>
        id.StartsWith("am:", StringComparison.Ordinal) || id.StartsWith("kg:", StringComparison.Ordinal);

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
        catch (Exception e) when (e is HttpRequestException or System.Text.Json.JsonException
                                  || (e is TaskCanceledException && !ct.IsCancellationRequested)) { return null; }
    }

    /// <summary>Apple Music (the Hong Kong store, which has Chinese titles; traditional characters made simplified).</summary>
    public static async Task<IReadOnlyList<Song>> AppleAsync(string query, CancellationToken ct = default)
    {
        var d = await GetAsync("https://itunes.apple.com/search?media=music&entity=song&country=hk&limit=25&term=" + Uri.EscapeDataString(query), ct);
        return d.List("results").Where(x => x.Long("trackId") > 0).Select(x => new Song(
            "am:" + x.Long("trackId").ToString(System.Globalization.CultureInfo.InvariantCulture),
            Hans.Of(x.Str("trackName")), Hans.Of(x.Str("artistName")), Hans.Of(x.Str("collectionName")),
            x.Str("artworkUrl100").Replace("100x100bb", "600x600bb"), (int)x.Long("trackTimeMillis"))).ToList();
    }

    /// <summary>酷狗.</summary>
    public static async Task<IReadOnlyList<Song>> KugouAsync(string query, CancellationToken ct = default)
    {
        var d = await GetAsync("http://mobilecdn.kugou.com/api/v3/search/song?page=1&pagesize=25&keyword=" + Uri.EscapeDataString(query), ct);
        return d.Obj("data").List("info").Where(x => x.Str("hash").Length > 0).Select(x => new Song(
            "kg:" + x.Str("hash"), x.Str("songname"), x.Str("singername").Replace("、", " / "), x.Str("album_name"),
            Charts.Https(x.Obj("trans_param").Str("union_cover").Replace("{size}", "400")), x.Int("duration") * 1000)).ToList();
    }

    /// <summary>What makes two songs the same: the core title, the main artist, and the version it is. The version is
    /// TrackMatch's words (live, 伴奏, 钢琴…) and any bracketed "…版" (治愈版, 催泪版), so 稻香(治愈版) is not 稻香.</summary>
    public static string Key(Song s) =>
        Charts.Norm(Charts.CoreTitle(s.Title)) + "|" + Charts.Norm(Hans.Of(s.Artist.Split(['/', ',', '、', '&']).FirstOrDefault() ?? ""))
        + "|" + string.Join(",", Tags(s.Title).Order(StringComparer.Ordinal));

    /// <summary>The version a title names: TrackMatch.Versions and every bracketed "…版".</summary>
    public static HashSet<string> Tags(string title)
    {
        var t = Hans.Of(title);
        var tags = TrackMatch.Versions(t);
        foreach (System.Text.RegularExpressions.Match m in System.Text.RegularExpressions.Regex.Matches(t, @"[(（\[【]([^)）\]】]*版)[)）\]】]"))
            tags.Add(Charts.Norm(m.Groups[1].Value));
        return tags;
    }

    /// <summary>A singer as written, for telling 周杰伦 from an upload signed "周杰伦.".</summary>
    private static string Written(string artist) => string.Join(" ", Hans.Of(artist).ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries));

    /// <summary>Whose copy plays (MoreSearch.pick), among the copies whose singer is written as most platforms write it
    /// first: a signed-in platform's that says it will play it, then one that may, then any of them (it plays as the
    /// same song elsewhere); only then the other copies, the same way.</summary>
    private static Song? Pick(IReadOnlyDictionary<string, Song> by, IReadOnlySet<string> signedIn)
    {
        var votes = by.Values.GroupBy(s => Written(s.Artist)).ToDictionary(g => g.Key, g => g.Count());
        var most = votes.Values.Max();
        foreach (var main in new[] { true, false })
        {
            var all = Order.Where(by.ContainsKey).Select(p => (p, s: by[p])).Where(x => (votes[Written(x.s.Artist)] == most) == main).ToList();
            var mine = all.Where(x => signedIn.Contains(x.p)).Select(x => x.s).ToList();
            if ((mine.FirstOrDefault(s => s.Playable == true) ?? mine.FirstOrDefault(s => s.Playable is null) ?? all.Select(x => x.s).FirstOrDefault()) is { } s)
                return s;
        }
        return null;
    }

    /// <summary>One row per song, from every source's results. A row scores what each platform's place gives it, the
    /// way ArtistCharts.merge joins the singer charts: (N + 1 − rank) / N, so first place is worth 1 on any platform
    /// and a song near the top of several outranks one that tops only one. A song NetEase does not carry (周杰伦's
    /// 一路向北, first on QQ, Apple Music and 酷狗) then leads its covers that top NetEase. Equal scores keep the order
    /// the platforms were taken in turns. A version the query does not ask for (Live, 钢琴, 催泪版…) counts half for
    /// each such word, as TrackMatch marks down versions that differ.</summary>
    public static List<Row> Merge(IReadOnlyList<(string Name, IReadOnlyList<Song> Songs)> lists, IReadOnlySet<string> signedIn, string query = "")
    {
        var asked = Charts.Norm(Hans.Of(query)) + " " + Hans.Of(query).ToLowerInvariant();
        var keys = new List<string>();
        var rows = new Dictionary<string, List<(string Name, Song Song)>>();
        var score = new Dictionary<string, double>();
        var most = lists.Count == 0 ? 0 : lists.Max(l => l.Songs.Count);
        for (var i = 0; i < most; i++)
            foreach (var l in lists)
            {
                if (i >= l.Songs.Count) continue;
                var k = Key(l.Songs[i]);
                if (!rows.TryGetValue(k, out var all)) { rows[k] = all = []; keys.Add(k); score[k] = 0; }
                if (all.Any(x => x.Name == l.Name)) continue;
                all.Add((l.Name, l.Songs[i]));
                score[k] += (double)(l.Songs.Count - i) / l.Songs.Count;
            }
        var output = new List<Row>();
        double Weight(string k) => score[k] * Math.Pow(0.5, Tags(rows[k][0].Song.Title).Count(t => !asked.Contains(t, StringComparison.Ordinal)));
        foreach (var k in keys.Select((k, at) => (k, at)).OrderByDescending(x => Weight(x.k)).ThenBy(x => x.at).Select(x => x.k))
        {
            var all = rows[k];
            if (Pick(all.ToDictionary(x => x.Name, x => x.Song), signedIn) is { } song)
                output.Add(new Row(song, all.Select(x => x.Name).ToArray()));
        }
        return output;
    }
}
