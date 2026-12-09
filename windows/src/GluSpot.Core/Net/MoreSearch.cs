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

    /// <summary>What makes two songs the same: the title without versions, and the main artist.</summary>
    public static string Key(Song s) =>
        Charts.Norm(Charts.CoreTitle(s.Title)) + "|" + Charts.Norm(Hans.Of(s.Artist.Split(['/', ',', '、', '&']).FirstOrDefault() ?? ""));

    /// <summary>Whose copy plays: a signed-in platform that says it will play it, then one that may, then any.</summary>
    private static Song? Pick(IReadOnlyDictionary<string, Song> by, IReadOnlySet<string> signedIn)
    {
        var mine = Order.Where(signedIn.Contains).Where(by.ContainsKey).Select(p => by[p]).ToList();
        return mine.FirstOrDefault(s => s.Playable == true) ?? mine.FirstOrDefault(s => s.Playable is null)
            ?? Order.Where(by.ContainsKey).Select(p => by[p]).FirstOrDefault();
    }

    /// <summary>Every source's results by rank, taken in turns, one row per song.</summary>
    public static List<Row> Merge(IReadOnlyList<(string Name, IReadOnlyList<Song> Songs)> lists, IReadOnlySet<string> signedIn)
    {
        var keys = new List<string>();
        var rows = new Dictionary<string, List<(string Name, Song Song)>>();
        var most = lists.Count == 0 ? 0 : lists.Max(l => l.Songs.Count);
        for (var i = 0; i < most; i++)
            foreach (var l in lists)
            {
                if (i >= l.Songs.Count) continue;
                var k = Key(l.Songs[i]);
                if (!rows.TryGetValue(k, out var all)) { rows[k] = all = []; keys.Add(k); }
                if (!all.Any(x => x.Name == l.Name)) all.Add((l.Name, l.Songs[i]));
            }
        var output = new List<Row>();
        foreach (var k in keys)
        {
            var all = rows[k];
            if (Pick(all.ToDictionary(x => x.Name, x => x.Song), signedIn) is { } song)
                output.Add(new Row(song, all.Select(x => x.Name).ToArray()));
        }
        return output;
    }
}
