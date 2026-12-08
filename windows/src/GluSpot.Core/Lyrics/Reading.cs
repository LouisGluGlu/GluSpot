namespace GluSpot.Core.Lyrics;

/// <summary>One unit of a line as it is read (a word, or a CJK character).</summary>
public sealed record ReadUnit(string Text, int StartMs, int DurationMs, bool SpaceAfter)
{
    public double Progress(int pos) =>
        pos >= StartMs + DurationMs ? 1 : pos <= StartMs ? 0 : (double)(pos - StartMs) / Math.Max(1, DurationMs);
}

/// <summary>A row of the lyric list: a line, or the three dots of an intro or interlude.</summary>
public abstract record LyricRow(int StartMs)
{
    public sealed record Line(int Index, LyricLine Value) : LyricRow(Value.StartMs);
    public sealed record Gap(LyricGap Value) : LyricRow(Value.StartMs);
}

/// <summary>How a line is read, unit by unit; a port of <c>apple/GluSpot/Lyrics/Reading.swift</c>
/// (Android LyricView.kt). Plain numbers, no views.</summary>
public static class Reading
{
    public const int LeadMs = 350;
    public const double Anchor = 0.43;
    public const double Unread = 0.55;
    public const double OtherScale = 0.88;
    public const double BlockGap = 1.75;
    public const double SparseMsPerUnit = 800.0;
    public const double SparseGrowth = 0.05;
    public const double SparseGlow = 0.60;
    public const int DissolveMs = 1400;

    public static double Smooth(double v)
    {
        var x = Math.Clamp(v, 0, 1);
        return x * x * (3 - 2 * x);
    }

    /// <summary>Opacity of a row <paramref name="distance"/> rows from the one being read.</summary>
    public static double Alpha(bool active, int distance)
    {
        if (active) return 1;
        if (distance <= 1) return 0.25;
        if (distance >= 3) return 0.10;
        return 0.25 + (0.10 - 0.25) * (distance - 1) / 2.0;
    }

    public static double Blur(int distance) => 2.2 * Math.Max(0, Math.Min(2.5, 1 + 0.85 * (distance - 1)));

    public static bool IsCjk(string t) => t.Any(Chars.IsCjk);

    public static List<(string Text, bool Space)> Pieces(string text)
    {
        var output = new List<(string, bool)>();
        // Any white space parts words: some LRCs space theirs with no-break spaces (U+00A0), which left a whole line
        // one "word" that then floated letter by letter with its gaps measured at nothing.
        foreach (var token in text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries))
        {
            if (!IsCjk(token)) { output.Add((token, true)); continue; }
            for (var i = 0; i < token.Length; i++)
            {
                // Keep surrogate pairs together.
                var piece = char.IsHighSurrogate(token[i]) && i + 1 < token.Length ? token.Substring(i++, 2) : token[i].ToString();
                output.Add((piece, i == token.Length - 1));
            }
        }
        return output;
    }

    public static List<ReadUnit> Units(LyricLine line)
    {
        if (line.TimedWords) return Units(line.Words);
        // No word timing: spread evenly over the line.
        var p = Pieces(line.Text);
        if (p.Count == 0) return [];
        var span = Math.Min(300 * p.Count + 600, Math.Max(400, (int)((line.EndMs - line.StartMs) * 0.85)));
        var each = span / p.Count;
        return p.Select((x, i) => new ReadUnit(x.Text, line.StartMs + i * each, each, x.Space)).ToList();
    }

    /// <summary>Timed words as units. A gap between words may come at the end of one, at the start of the next, as
    /// a word of its own, or as a no-break or ideographic space: any of them puts space after the word before.</summary>
    public static List<ReadUnit> Units(IEnumerable<LyricWord> words)
    {
        var output = new List<ReadUnit>();
        foreach (var w in words)
        {
            var text = w.Text.Trim();
            var gapBefore = w.Text.Length > 0 && char.IsWhiteSpace(w.Text[0]);
            if (gapBefore && output.Count > 0) output[^1] = output[^1] with { SpaceAfter = true };
            if (text.Length == 0) continue;
            output.Add(new ReadUnit(text, w.StartMs, w.DurationMs, char.IsWhiteSpace(w.Text[^1])));
        }
        return output;
    }

    /// <summary>An aside's reading window: its own clock, or the end of its line and the start of the next.</summary>
    public static (int Start, int End) AsideWindow(LyricLine line, LyricLine? next)
    {
        if (line.AsideStartMs >= 0 && line.AsideEndMs > line.AsideStartMs) return (line.AsideStartMs, line.AsideEndMs);
        var start = line.StartMs + (int)((line.EndMs - line.StartMs) * 0.8);
        var end = line.EndMs;
        if (next is not null && next.EndMs > next.StartMs)
        {
            var candidate = next.StartMs + (int)((next.EndMs - next.StartMs) * 0.25);
            if (candidate > start) end = candidate;
        }
        return (start, end);
    }

    public static List<ReadUnit> AsideUnits(LyricLine line, (int Start, int End) w)
    {
        if (line.AsideStartMs >= 0 && line.AsideWords.Count > 0) return Units(line.AsideWords);
        var p = Pieces(line.Aside);
        var each = (double)(w.End - w.Start) / Math.Max(1, p.Count);
        return p.Select((x, i) =>
        {
            var start = w.Start + (int)(i * each);
            return new ReadUnit(x.Text, start, Math.Max(1, w.Start + (int)((i + 1) * each) - start), x.Space);
        }).ToList();
    }

    public static bool AsideLive(LyricLine line, LyricLine? next, int pos)
    {
        if (line.Aside.Length == 0) return false;
        var w = AsideWindow(line, next);
        return pos >= w.Start - 200 && pos <= w.End + DissolveMs + 200;
    }

    /// <summary>The rise travels through the sentence as a wave.</summary>
    public static double Lift(double progress, int index, int count)
    {
        if (progress <= 0) return 0;
        if (progress >= 1) return 1;
        int launch = Math.Max(0, index - 1), landing = Math.Min(count + 2, index + 4);
        return Smooth((progress * (count + 2) - launch) / (landing - launch));
    }

    public readonly record struct GlyphFrame(double Scale, double Lift, double Read, double Glow);

    private static readonly double[][] Wave =
    [
        [0, 0, 0, 0, 0], [1, 0, 0, 0, 0], [2, 1, 0, 0, 0], [2, 2, 1, 0, 0],
        [2, 2, 2, 1, 0], [1, 2, 2, 2, 1], [0, 1, 1, 1, 0], [0, 0, 0, 0, 0],
    ];

    /// <summary>A long note read letter by letter: growth, rise, fill and glow of letter <paramref name="index"/>.</summary>
    public static GlyphFrame Glyph(double progress, int index, int count)
    {
        var n = Math.Max(1, count);
        var i = Math.Clamp(index, 0, n - 1);
        var p = Math.Clamp(progress, 0, 1);
        var at = p * (Wave.Length - 1);
        var left = Math.Min(Wave.Length - 2, (int)at);
        var blend = Smooth(at - left);
        var spatial = n == 1 ? 0 : 4.0 * i / (n - 1);
        var s = Math.Min(3, (int)spatial);
        var f = spatial - s;
        double Level(double[] w) => w[s] + (w[s + 1] - w[s]) * f;
        var shine = (Level(Wave[left]) * (1 - blend) + Level(Wave[left + 1]) * blend) / 2;
        return new GlyphFrame(1 + SparseGrowth * shine, Lift(p, i, n), Math.Clamp(2 * p * n - i, 0, 1), SparseGlow * shine);
    }

    /// <summary>Rows shown: lines, with three-dot rows for the intro and every interlude.</summary>
    public static List<LyricRow> Rows(IReadOnlyList<LyricLine> lines)
    {
        var gaps = LyricGap.Of(lines).ToLookup(g => g.AfterLine);
        var output = new List<LyricRow>();
        output.AddRange(gaps[-1].Select(g => new LyricRow.Gap(g)));
        for (var i = 0; i < lines.Count; i++)
        {
            output.Add(new LyricRow.Line(i, lines[i]));
            output.AddRange(gaps[i].Select(g => new LyricRow.Gap(g)));
        }
        return output;
    }
}
