using System.Text;
using System.Text.RegularExpressions;

namespace GluSpot.Core.Colors;

/// <summary>Where the colour change lands: the first full chorus. A port of <c>apple/GluSpot/Sea/SeaClimax.swift</c>
/// (Android SeaClimax.kt).</summary>
public static class SeaClimax
{
    public const int AgreeMs = 3000;
    public sealed record Line(int Ms, string Text);
    public sealed record Section(int PickMs, int HeadMs, int EndMs, bool Unbroken);

    private static readonly Regex Credit = new(@"^\s*(?:produced|written|composed|arranged|mixed|mastered|engineered|assistant|recorded|photography|lyrics?|music|vocals?|programming|作词|作曲|编曲|制作|混音|母带|录音|和声|监制|出品|发行|词|曲)\b|\bby\b.*\b(?:at|and)\b|[:：]", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    private static readonly Regex Brackets = new(@"[(\[（【「『].*?[)\]）】」』]", RegexOptions.Compiled);
    private static readonly Regex Word = new(@"[\p{L}\p{N}]+", RegexOptions.Compiled);
    private static readonly Regex FillerRun = new("^(?:la|na|oh|da|woo|hey)+$", RegexOptions.Compiled);
    private static readonly HashSet<string> Filler =
        [.. "oh ooh oooh ah ahh yeah yea la na hey woo woah whoa uh huh mm mmm hmm ha baby da ay eh ohh yeh ya".Split(' ')];

    public static string Normal(string text)
    {
        var folded = text.Normalize(NormalizationForm.FormKC).ToLowerInvariant();
        var words = Word.Matches(Brackets.Replace(folded, " ")).Select(m => m.Value).ToList();
        return words.All(w => Filler.Contains(w) || FillerRun.IsMatch(w)) ? "" : string.Concat(words);
    }

    public static List<Line> LyricLines(IEnumerable<Line> lines) =>
        lines.Where(l => !Credit.IsMatch(l.Text)).Select(l => new Line(l.Ms, Normal(l.Text)))
            .Where(l => l.Text.Length >= 2).OrderBy(l => l.Ms).ToList();

    private static HashSet<string> Bigrams(string t) =>
        t.Length < 2 ? [t] : Enumerable.Range(0, t.Length - 1).Select(i => t.Substring(i, 2)).ToHashSet();

    public static bool Alike(string a, string b)
    {
        if (a == b) return true;
        int lo = Math.Min(a.Length, b.Length), hi = Math.Max(a.Length, b.Length);
        if (lo < 4 || hi > 1.6 * lo) return false;
        var x = Bigrams(a);
        var y = Bigrams(b);
        return 2.0 * x.Intersect(y).Count() / (x.Count + y.Count) >= 0.72;
    }

    /// <summary>Groups of repeated line blocks, each a list of line ranges [lo, hi).</summary>
    public static List<List<(int Lo, int Hi)>> RepeatedBlocks(IReadOnlyList<string> texts)
    {
        var n = texts.Count;
        if (n < 4) return [];
        var same = new bool[n + 2, n + 2];
        var run = new bool[n, n];
        var starts = new bool[n, n];
        for (var i = 0; i < n; i++)
            for (var j = i + 1; j < n; j++)
                if (Alike(texts[i], texts[j])) { same[i + 1, j + 1] = true; same[j + 1, i + 1] = true; }
        for (var i = 0; i < n; i++)
            for (var j = 0; j < n; j++) run[i, j] = same[i + 1, j + 1] && (same[i, j] || same[i + 2, j + 2]);
        for (var i = 0; i < n; i++)
            for (var j = 0; j < n; j++) starts[i, j] = run[i, j] && !(i > 0 && j > 0 && run[i - 1, j - 1]);
        bool RowAny(bool[,] m, int i) { for (var j = 0; j < n; j++) if (m[i, j]) return true; return false; }

        var blocks = new List<(int Lo, int Hi)>();
        var first = -1;
        for (var i = 0; i <= n; i++)
        {
            var repeated = i < n && RowAny(run, i);
            var boundary = !repeated || (first >= 0 && RowAny(starts, i));
            if (first >= 0 && boundary) { blocks.Add((first, i)); first = -1; }
            if (repeated && first < 0) first = i;
        }
        var owner = Enumerable.Repeat(-1, n).ToArray();
        for (var b = 0; b < blocks.Count; b++) for (var k = blocks[b].Lo; k < blocks[b].Hi; k++) owner[k] = b;
        var parent = Enumerable.Range(0, blocks.Count).ToArray();
        int Root(int x) { while (parent[x] != x) x = parent[x]; return x; }
        for (var i = 0; i < n; i++)
            for (var j = 0; j < n; j++)
                if (run[i, j] && owner[i] >= 0 && owner[j] >= 0) parent[Root(owner[i])] = Root(owner[j]);
        var order = new List<int>();
        var groups = new Dictionary<int, List<(int Lo, int Hi)>>();
        for (var b = 0; b < blocks.Count; b++)
        {
            var key = Root(b);
            if (!groups.TryGetValue(key, out var list)) { order.Add(key); groups[key] = list = []; }
            list.Add(blocks[b]);
        }
        var output = new List<List<(int, int)>>();
        foreach (var key in order)
        {
            var merged = new List<(int Lo, int Hi)>();
            foreach (var m in groups[key])
            {
                if (merged.Count == 0) { merged.Add(m); continue; }
                var last = merged[^1];
                var touching = m.Lo == last.Hi;
                var repeats = false;
                for (var r = last.Lo; r < last.Hi && !repeats; r++)
                    for (var c = m.Lo; c < m.Hi; c++) if (run[r, c]) { repeats = true; break; }
                if (m.Lo < last.Hi || (touching && !repeats)) merged[^1] = (last.Lo, Math.Max(last.Hi, m.Hi));
                else merged.Add(m);
            }
            if (merged.Count >= 2) output.Add(merged.Select(x => (x.Lo, x.Hi)).ToList());
        }
        return output;
    }

    private sealed record Block(int Lo, int Hi, int Group);

    public static Section? LyricSection(IEnumerable<Line> lines, int durationMs)
    {
        var sung = LyricLines(lines);
        var blocks = new List<Block>();
        var found = RepeatedBlocks(sung.Select(l => l.Text).ToList());
        for (var g = 0; g < found.Count; g++) foreach (var r in found[g]) blocks.Add(new Block(r.Lo, r.Hi, g));
        blocks = blocks.OrderBy(b => b.Lo).ThenBy(b => b.Hi).ThenBy(b => b.Group).ToList();
        var count = new Dictionary<int, int>();
        var follow = new Dictionary<(int A, int B), int>();
        foreach (var b in blocks) count[b.Group] = count.GetValueOrDefault(b.Group) + 1;
        for (var i = 0; i + 1 < blocks.Count; i++)
        {
            Block a = blocks[i], b = blocks[i + 1];
            if (a.Group != b.Group && b.Lo - a.Hi <= 1) follow[(a.Group, b.Group)] = follow.GetValueOrDefault((a.Group, b.Group)) + 1;
        }
        var linked = follow.Where(f => f.Value >= 2 && f.Value >= 0.75 * count.GetValueOrDefault(f.Key.A)).Select(f => f.Key).ToHashSet();
        var occurrences = new List<List<Block>>();
        foreach (var b in blocks)
        {
            if (occurrences.Count > 0 && occurrences[^1] is var cur && cur[^1] is var end && b.Lo - end.Hi <= 1
                && linked.Contains((end.Group, b.Group)) && cur.All(x => x.Group != b.Group))
                cur.Add(b);
            else occurrences.Add([b]);
        }
        var order = new List<int>();
        var sections = new Dictionary<int, List<List<Block>>>();
        foreach (var o in occurrences)
        {
            if (!sections.TryGetValue(o[0].Group, out var list)) { order.Add(o[0].Group); sections[o[0].Group] = list = []; }
            list.Add(o);
        }
        var latest = durationMs > 0 ? (int)(durationMs * 0.75) : int.MaxValue;
        List<Block>? best = null;
        var bestCover = 0;
        foreach (var key in order)
        {
            var section = sections[key];
            if (section.Count < 2) continue;
            var inside = new bool[sung.Count];
            foreach (var o in section) for (var k = o[0].Lo; k < o[^1].Hi; k++) inside[k] = true;
            var cover = inside.Count(x => x);
            var hit = section.FirstOrDefault(o =>
            {
                var lo = o[0].Lo;
                var at = sung[lo].Ms;
                return Enumerable.Range(0, lo).Count(k => !inside[k]) >= 4 && at >= 12_000 && at <= latest;
            });
            if (hit is null || cover < 4) continue;
            if (durationMs > 0 && sung[hit[0].Lo].Ms > 0.6 * durationMs) cover /= 3;
            if (cover > bestCover) { best = hit; bestCover = cover; }
        }
        if (best is null) return null;
        var core = best.FirstOrDefault(b => count.GetValueOrDefault(b.Group) >= 3) ?? best[0];
        return new Section(sung[core.Lo].Ms, sung[best[0].Lo].Ms, sung[best[^1].Hi - 1].Ms, best.Count == 1);
    }

    public static int? Choose(int? neteaseMs, Section? section, int durationMs)
    {
        var netease = neteaseMs;
        if (netease is { } n && durationMs > 0 && (n < (int)(durationMs * 0.05) || n > (int)(durationMs * 0.75))) netease = null;
        if (section is null) return netease;
        if (netease is { } m && m >= section.HeadMs - AgreeMs && m <= section.PickMs + AgreeMs) return m;
        return section.PickMs;
    }
}
