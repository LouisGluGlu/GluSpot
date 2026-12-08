using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using GluSpot.Core.Net;

namespace GluSpot.Core.Library;

/// <summary>One place on a platform's artist chart.</summary>
public sealed record ChartArtist(string Id, string Name, string Avatar, int Rank, int LastRank);

/// <summary>An artist across the charts: their place on each, and a combined score.</summary>
public sealed record MergedArtist(string Name, string Avatar, string? NeteaseId, IReadOnlyDictionary<string, int> Ranks, int? Trend, double Score);

/// <summary>A song across the charts: the copy to play, its place on each, and a combined score.</summary>
public sealed record ChartSong(Song Song, IReadOnlyDictionary<string, int> Ranks, double Score);

/// <summary>GluSpot's charts (the Apple app's Charts in Artists.swift): NetEase, QQ 音乐 and 酷狗 joined. Each chart
/// gives (N + 1 − rank) / N, so first place is worth 1 wherever it is.</summary>
public static class Charts
{
    public sealed record Def(string Id, string Label, long? Netease, int? Qq, int? Kugou);

    public static readonly IReadOnlyList<Def> Songs =
    [
        new("hot", "热歌榜", 3778678, 26, 8888), new("rising", "飙升榜", 19723756, 62, 6666),
        new("new", "新歌榜", 3779629, 27, null), new("cn", "华语榜", null, 5, 31308),
        new("west", "欧美榜", 2809513713, 3, 31310), new("kr", "韩语榜", 745956260, 16, 31311),
        new("jp", "日语榜", 5059644681, 17, 31312),
    ];

    public static readonly IReadOnlyList<string> Regions = ["华语", "欧美", "韩国", "日本"];

    /// <summary>The platforms in the order their copy is preferred (MoreSearch.order without Apple).</summary>
    public static readonly IReadOnlyList<string> Order = ["netease", "qq", "kugou"];

    public static Def Of(string id) => Songs.FirstOrDefault(d => d.Id == id) ?? Songs[0];

    private static readonly Regex Brackets = new(@"[\(（\[【][^\)）\]】]*[\)）\]】]", RegexOptions.Compiled);

    /// <summary>Letters and digits only, case and width folded (BiliMatch.norm).</summary>
    public static string Norm(string s)
    {
        var folded = s.Normalize(NormalizationForm.FormKC).ToLowerInvariant();
        var b = new StringBuilder(folded.Length);
        foreach (var c in folded) if (char.IsLetterOrDigit(c)) b.Append(c);
        return b.ToString();
    }

    /// <summary>The title without (feat. …), (Live) and the like (BiliMatch.coreTitle).</summary>
    public static string CoreTitle(string title)
    {
        var t = Brackets.Replace(title, "").Trim();
        return t.Length == 0 ? title : t;
    }

    /// <summary>One song wherever it ranks: the core title and the first artist (MoreSearch.key).</summary>
    public static string Key(Song s) =>
        Norm(CoreTitle(s.Title)) + "|" + Norm(s.Artist.Split(['/', ',', '、', '&']).FirstOrDefault() ?? "");

    public static string ArtistKey(string name) => Norm(name.Split(" (")[0].Split('（')[0]);

    public static List<ChartSong> Merge(IReadOnlyList<(string Name, IReadOnlyList<Song> Songs)> charts)
    {
        var lists = charts.Where(c => c.Songs.Count > 0).ToList();
        var keys = new List<string>();
        var rows = new Dictionary<string, Dictionary<string, (Song Song, int Rank)>>();
        foreach (var (name, songs) in lists)
            for (var i = 0; i < songs.Count; i++)
            {
                var k = Key(songs[i]);
                if (!rows.TryGetValue(k, out var row)) { keys.Add(k); rows[k] = row = []; }
                row.TryAdd(name, (songs[i], i + 1));
            }
        var sizes = lists.ToDictionary(c => c.Name, c => Math.Max(1, c.Songs.Count));
        var output = keys.Select(k =>
        {
            var by = rows[k];
            var pick = Order.Select(p => by.TryGetValue(p, out var v) ? v.Song : null).First(s => s is not null)!;
            var score = by.Sum(e => (double)(sizes[e.Key] + 1 - e.Value.Rank) / sizes[e.Key]);
            return new ChartSong(pick, by.ToDictionary(e => e.Key, e => e.Value.Rank), score);
        });
        return Stable(output, s => s.Score).Take(100).ToList();
    }

    public static List<MergedArtist> Merge(IReadOnlyList<(string Name, IReadOnlyList<ChartArtist> List)> charts)
    {
        var lists = charts.Where(c => c.List.Count > 0).ToList();
        var keys = new List<string>();
        var rows = new Dictionary<string, Dictionary<string, ChartArtist>>();
        foreach (var (name, list) in lists)
            foreach (var a in list)
            {
                var k = ArtistKey(a.Name);
                if (k.Length == 0) continue;
                if (!rows.TryGetValue(k, out var row)) { keys.Add(k); rows[k] = row = []; }
                row.TryAdd(name, a);
            }
        var sizes = lists.ToDictionary(c => c.Name, c => Math.Max(1, c.List.Count));
        var output = keys.Select(k =>
        {
            var by = rows[k];
            var first = Order.Select(p => by.GetValueOrDefault(p)).First(a => a is not null)!;
            var ne = by.GetValueOrDefault("netease");
            var avatar = new[] { by.GetValueOrDefault("qq"), ne, by.GetValueOrDefault("kugou") }.Select(a => a?.Avatar ?? "").FirstOrDefault(a => a.Length > 0) ?? "";
            var score = by.Sum(e => (double)(sizes[e.Key] + 1 - e.Value.Rank) / sizes[e.Key]);
            return new MergedArtist(first.Name.Split(" (")[0], avatar, ne?.Id, by.ToDictionary(e => e.Key, e => e.Value.Rank),
                ne is null ? null : ne.LastRank <= 0 ? 0 : ne.LastRank - ne.Rank, score);
        });
        return Stable(output, a => a.Score).Take(100).ToList();
    }

    /// <summary>Highest first; equals keep their order.</summary>
    private static IEnumerable<T> Stable<T>(IEnumerable<T> list, Func<T, double> by) =>
        list.Select((x, i) => (x, i)).OrderByDescending(p => by(p.x)).ThenBy(p => p.i).Select(p => p.x);

    /// <summary>How well a NetEase result is the wanted song, 0–4 (LyricService.score): title (2, or 1 when one holds
    /// the other), artist, and length within 3 s or 2 %.</summary>
    public static int Score(Song candidate, string title, string artist, int ms)
    {
        string t1 = Norm(CoreTitle(candidate.Title)), t2 = Norm(CoreTitle(title)), a1 = Norm(candidate.Artist), a2 = Norm(artist.Split(['/', ',', '、', '&']).FirstOrDefault() ?? "");
        var s = 0;
        if (t1.Length > 0 && t1 == t2) s += 2;
        else if (t1.Length > 0 && t2.Length > 0 && (t1.Contains(t2) || t2.Contains(t1))) s += 1;
        if (a1.Length > 0 && a2.Length > 0 && (a1.Contains(a2) || a2.Contains(a1))) s += 1;
        if (candidate.DurationMs > 0 && ms > 0 && Math.Abs(candidate.DurationMs - ms) <= Math.Max(3000, candidate.DurationMs / 50)) s += 1;
        return s;
    }

    /// <summary>Plays from NetEase: an id of digits only.</summary>
    public static bool IsNetease(string id) => id.Length > 0 && id.All(char.IsAsciiDigit);

    public static string Label(string platform) => platform switch { "netease" => "网易云", "qq" => "QQ", "kugou" => "酷狗", _ => platform };

    internal static string Https(string url) => url.StartsWith("http://", StringComparison.Ordinal) ? "https://" + url[7..] : url;
    internal static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
}
