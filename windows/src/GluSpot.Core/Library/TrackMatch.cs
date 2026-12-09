using System.Text.RegularExpressions;

namespace GluSpot.Core.Library;

/// <summary>How sure it is that two descriptions are the same recording, 0–100 (apple Match.swift TrackMatch, Android
/// TrackMatch.kt; the shape of the score follows spotDL's matcher, MIT).</summary>
public static partial class TrackMatch
{
    public const int Exact = 86, Likely = 72;

    private static readonly string[] Words = ["live", "现场", "remix", "cover", "翻唱", "翻自", "伴奏", "instrumental", "acoustic", "demo", "karaoke", "8d",
        "加速", "降速", "slowed", "sped up", "reverb", "dj", "钢琴", "piano", "吉他", "八音盒", "铃声", "片段", "男声", "女声", "粤语", "国语"];

    [GeneratedRegex(@"\s+(feat|ft)\.?\s.*$", RegexOptions.IgnoreCase)]
    private static partial Regex Feat();

    [GeneratedRegex(@"\s+[-–—]\s+.*$")]
    private static partial Regex Dash();

    [GeneratedRegex(@"[(（].*?[)）]")]
    private static partial Regex Paren();

    private static string Clean(string s) => BiliMatch.Norm(Hans.Of(s));

    /// <summary>The title without brackets, "feat. …" and " - …".</summary>
    public static string Core(string title)
    {
        var t = Dash().Replace(Feat().Replace(BiliMatch.CoreTitle(title), ""), "").Trim();
        return t.Length == 0 ? title : t;
    }

    /// <summary>100 less the edit distance as a share of the longer.</summary>
    public static int Ratio(string a, string b)
    {
        if (a == b) return 100;
        if (a.Length == 0 || b.Length == 0) return 0;
        var prev = Enumerable.Range(0, b.Length + 1).ToArray();
        for (var i = 1; i <= a.Length; i++)
        {
            var cur = new int[b.Length + 1];
            cur[0] = i;
            for (var j = 1; j <= b.Length; j++)
                cur[j] = Math.Min(Math.Min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
            prev = cur;
        }
        return 100 - 100 * prev[b.Length] / Math.Max(a.Length, b.Length);
    }

    public static IReadOnlyList<string> Names(string line) =>
        Hans.Of(line).Split(['/', ',', '，', '、', '&', ';'], StringSplitOptions.RemoveEmptyEntries)
            .Select(x => BiliMatch.Norm(Paren().Replace(x, ""))).Where(x => x.Length > 0).ToList();

    /// <summary>The same singer, for playing a song as its copy on another platform: one name the same, or one holding
    /// the other with nothing Chinese besides (G.E.M.邓紫棋 and 邓紫棋, not 田馥甄的小迷妹 and 田馥甄).</summary>
    public static bool SameSinger(string a, string b)
    {
        if (string.IsNullOrWhiteSpace(a) || string.IsNullOrWhiteSpace(b)) return true;
        var y = Names(b);
        return Names(a).Any(p => y.Any(q => p == q || Holds(p, q) || Holds(q, p)));
        static bool Holds(string p, string q) =>
            q.Length >= 2 && p.Contains(q, StringComparison.Ordinal) && !p.Replace(q, "").Any(c => c is >= '㐀' and <= '鿿');
    }

    /// <summary>The same version: the same version words and "…版" (稻香 is not 稻香(治愈版), 晴天 not 晴天 (Live)).</summary>
    public static bool SameVersion(string title, string title2) => GluSpot.Core.Net.MoreSearch.Tags(title).SetEquals(GluSpot.Core.Net.MoreSearch.Tags(title2));

    /// <summary>The version words a title carries (live, 伴奏, 钢琴…).</summary>
    public static HashSet<string> Versions(string title)
    {
        var t = title.ToLowerInvariant();
        return Words.Where(v => v.All(c => c is >= 'a' and <= 'z' or ' ')
            ? Regex.IsMatch(t, "(?<![a-z])" + Regex.Escape(v) + "(?![a-z])")
            : t.Contains(v, StringComparison.Ordinal)).ToHashSet();
    }

    public static int Score(string title, string artist, int ms, string title2, string artist2, int ms2)
    {
        var name = Math.Max(Ratio(Clean(title), Clean(title2)), Ratio(Clean(Core(title)), Clean(Core(title2))) - 2);
        var differ = Versions(Hans.Of(title));
        differ.SymmetricExceptWith(Versions(Hans.Of(title2)));
        var other = 18 * differ.Count;
        var x = Names(artist);
        var y = Names(artist2);
        static int Pair(string p, string q) =>
            p == q ? 100 : Math.Min(p.Length, q.Length) >= 2 && (p.Contains(q, StringComparison.Ordinal) || q.Contains(p, StringComparison.Ordinal)) ? 92 : Ratio(p, q);
        var who = x.Count == 0 || y.Count == 0 ? 78 : x.SelectMany(p => y.Select(q => Pair(p, q))).DefaultIfEmpty(0).Max();
        if (name < 60 || who < 60) return 0;
        var time = ms <= 0 || ms2 <= 0 ? 82 : 100 * Math.Exp(-0.1 * Math.Max(0, Math.Abs(ms - ms2) / 1000.0 - 3));
        if (time < 20) return 0;
        return Math.Clamp((int)(0.45 * name + 0.35 * who + 0.20 * time) - other, 0, 100);
    }
}
