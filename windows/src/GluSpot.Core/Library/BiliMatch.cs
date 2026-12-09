using GluSpot.Core.Net;

namespace GluSpot.Core.Library;

/// <summary>Traditional to Simplified Chinese (Hans.of). The conversion is the platform's: the app sets
/// <see cref="Convert"/> at start; until then, and in tests, names are compared as they are.</summary>
public static class Hans
{
    public static Func<string, string> Convert { get; set; } = s => s;

    public static string Of(string s) => string.IsNullOrEmpty(s) ? s : Convert(s);
}

/// <summary>Names compared across platforms, and which Bilibili upload is the song (BiliMatch in Match.swift).</summary>
public static class BiliMatch
{
    public const double Accept = 70;

    public sealed record Wanted(string Title, string Artist, int DurationMs);
    public sealed record Video(string Bvid, string Title, string Author, int DurationMs, long Plays, string Category);
    public sealed record Part(long Cid, string Name, int DurationMs);

    private static readonly string[] OtherVersions =
    [
        "翻唱", "cover", "伴奏", "纯音乐", "钢琴", "吉他", "教程", "教学", "弹唱", "live", "现场", "演唱会", "remix", "混音",
        "dj", "加速", "降速", "慢速", "0.8x", "1.2x", "1.5x", "片段", "reaction", "循环", "小时", "改编", "鬼畜", "卡拉ok",
        "ktv", "女声版", "男声版", "8d", "抖音版", "乐器", "口琴", "古筝", "二胡", "唢呐", "八音盒", "nightcore",
    ];
    private static readonly string[] Good = ["hi-res", "hires", "无损", "官方", "音频", "高音质", "mv"];

    private static string Folded(string s) => s.Normalize(System.Text.NormalizationForm.FormKC).ToLowerInvariant();

    public static string Norm(string s) => Charts.Norm(s);

    public static string CoreTitle(string title) => Charts.CoreTitle(title);

    public static IReadOnlyList<string> Names(string line) =>
        line.Split(['/', ',', '，', '、', '&', ';']).Select(Norm).Where(n => n.Length > 0).ToList();

    /// <summary>Characters of <paramref name="a"/> found in <paramref name="b"/> in order, as a share of a.</summary>
    public static double Overlap(string a, string b)
    {
        if (a.Length == 0 || b.Length == 0) return 0;
        var dp = new int[b.Length + 1];
        foreach (var c in a)
        {
            var prev = 0;
            for (var j = 0; j < b.Length; j++)
            {
                var t = dp[j + 1];
                dp[j + 1] = c == b[j] ? prev + 1 : Math.Max(dp[j + 1], dp[j]);
                prev = t;
            }
        }
        return (double)dp[b.Length] / a.Length;
    }

    public static double Score(Wanted song, Video v)
    {
        string title = Norm(CoreTitle(song.Title)), vt = Norm(v.Title), author = Norm(v.Author);
        var s = 0.0;
        if (title.Length > 0 && vt.Contains(title, StringComparison.Ordinal)) s += 40;
        else
        {
            var o = Overlap(title, vt);
            if (o < 0.6) return double.NegativeInfinity;
            s += 30 * o;
        }
        // A known artist must show up, or a cover with the same name and length would pass.
        var who = Names(Hans.Of(song.Artist));
        var hans = Norm(Hans.Of(v.Title));
        var seen = who.Any(n => vt.Contains(n, StringComparison.Ordinal) || hans.Contains(n, StringComparison.Ordinal) || author.Contains(n, StringComparison.Ordinal));
        if (who.Count > 0 && !seen) return double.NegativeInfinity;
        if (seen) s += 25;
        if (who.Contains(author)) s += 10;
        if (song.DurationMs > 0 && v.DurationMs > 0)
        {
            var d = Math.Abs(song.DurationMs - v.DurationMs) / 1000.0;
            s += d <= 8 ? 25 : d <= 20 ? 15 : d <= 45 ? 5 : v.DurationMs > song.DurationMs * 2.2 ? 0 : -35;
        }
        string raw = Folded(v.Title), own = Folded(song.Title);
        s -= Math.Min(60, 25 * OtherVersions.Count(w => raw.Contains(w, StringComparison.Ordinal) && !own.Contains(w, StringComparison.Ordinal)));
        if (v.Category.Contains("音乐") || v.Category.Contains("mv", StringComparison.OrdinalIgnoreCase) || v.Category.Contains("演奏")) s += 5;
        s += Math.Min(9, 3 * Good.Count(w => raw.Contains(w, StringComparison.Ordinal)));
        return s + Math.Min(10, 2 * Math.Log10(Math.Max(0, v.Plays) + 1));
    }

    /// <summary>The confident candidates, best first.</summary>
    public static IReadOnlyList<Video> Ranked(Wanted song, IEnumerable<Video> candidates)
    {
        var seen = new HashSet<string>();
        return candidates.Where(v => seen.Add(v.Bvid)).Select(v => (v, s: Score(song, v))).Where(p => p.s >= Accept)
            .OrderByDescending(p => p.s).Select(p => p.v).ToList();
    }

    public static IReadOnlyList<string> Queries(Wanted song)
    {
        var t = CoreTitle(song.Title);
        var a = song.Artist.Split(['/', ',', '、', '&']).FirstOrDefault()?.Trim() ?? "";
        var space = new System.Text.RegularExpressions.Regex(@"\s+");
        var output = new List<string>();
        foreach (var q in new[] { $"{t} {a} 无损", $"{a} {t} 无损", $"{t} 无损" }.Select(q => space.Replace(q.Trim(), " ")))
            if (!output.Contains(q)) output.Add(q);
        return output;
    }

    /// <summary>Which part of a video is the song; null when none fits.</summary>
    public static long? PartOf(IReadOnlyList<Part> pages, string videoTitle, string title, int durationMs)
    {
        bool Fits(int len) => durationMs <= 0 || len <= 0 || Math.Abs(len - durationMs) <= 45_000;
        if (pages.Count == 1) return Fits(pages[0].DurationMs) ? pages[0].Cid : null;
        var t = Norm(CoreTitle(title));
        (long Cid, double S)? best = null;
        foreach (var p in pages.Where(p => Fits(p.DurationMs)))
        {
            var s = 0.0;
            if (t.Length > 0 && Norm(p.Name + videoTitle).Contains(t, StringComparison.Ordinal)) s += 55;
            if (t.Length > 0 && Norm(p.Name).Contains(t, StringComparison.Ordinal)) s += 20;
            if (durationMs > 0 && p.DurationMs > 0) s += 30 - Math.Min(30, Math.Abs(p.DurationMs - durationMs) / 1500.0);
            if (s >= 55 && s > (best?.S ?? -1)) best = (p.Cid, s);
        }
        return best?.Cid;
    }

    /// <summary>Whether two artist lines share a name (LyricService.sameArtist); an empty one agrees with anything.</summary>
    public static bool SameArtist(string a, string b)
    {
        if (string.IsNullOrWhiteSpace(a) || string.IsNullOrWhiteSpace(b)) return true;
        var y = Names(Hans.Of(b));
        return Names(Hans.Of(a)).Any(p => y.Any(q => p == q || p.Contains(q, StringComparison.Ordinal) || q.Contains(p, StringComparison.Ordinal)));
    }
}
