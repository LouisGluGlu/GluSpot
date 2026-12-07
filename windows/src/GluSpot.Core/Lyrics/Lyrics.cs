using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace GluSpot.Core.Lyrics;

public sealed record LyricWord(string Text, int StartMs, int DurationMs)
{
    public int EndMs => StartMs + DurationMs;
}

/// <summary>One sung line. <c>Aside</c> is the bracketed backing vocal under it, without brackets.</summary>
public sealed record LyricLine(int StartMs, int EndMs, string Text, IReadOnlyList<LyricWord> Words)
{
    public string Translation { get; init; } = "";
    public string Aside { get; init; } = "";
    public IReadOnlyList<LyricWord> AsideWords { get; init; } = [];
    public int AsideStartMs { get; init; } = -1;
    public int AsideEndMs { get; init; } = -1;
    public bool TimedWords => Words.Count > 0;
}

/// <summary>The raw texts one source gives (NetEase yrc / lrc / translation).</summary>
public sealed record LyricSource(string Yrc = "", string Lrc = "", string Translation = "");

internal static class Chars
{

    public static bool IsIdeographic(char c) =>
        c is >= '㐀' and <= '䶿' or >= '一' and <= '鿿' or >= '豈' and <= '﫿' or '〇';

    public static bool IsCjk(char c) =>
        IsIdeographic(c) || c is >= '぀' and <= 'ヿ' or >= '가' and <= '힯' or >= 'ᄀ' and <= 'ᇿ'
            or >= '㄰' and <= '㆏' or >= 'ㇰ' and <= 'ㇿ';
}

/// <summary>Bracketed asides move to their own row (Android Lyrics.kt, Asides).</summary>
public static class Asides
{
    private static bool Open(char c) => c is '(' or '（';
    private static bool Close(char c) => c is ')' or '）';
    private static readonly Regex Gaps = new(" {2,}", RegexOptions.Compiled);

    internal static bool[] Mask(string text)
    {
        var inside = new bool[text.Length];
        int depth = 0, start = -1;
        for (var i = 0; i < text.Length; i++)
        {
            var c = text[i];
            if (Open(c))
            {
                if (depth == 0) start = i;
                depth++;
            }
            else if (Close(c) && depth > 0)
            {
                depth--;
                if (depth == 0 && start >= 0)
                {
                    if (text[(start + 1)..i].Trim().Length > 0) for (var k = start; k <= i; k++) inside[k] = true;
                    start = -1;
                }
            }
        }
        return inside;
    }

    private static string Strip(string s) => new(s.Where(c => !Open(c) && !Close(c)).ToArray());

    private static string Pick(string s, bool[] mask, bool want)
    {
        var b = new StringBuilder();
        for (var i = 0; i < s.Length; i++) if (mask[i] == want) b.Append(s[i]);
        return b.ToString();
    }

    public static LyricLine Split(LyricLine line)
    {
        if (!line.Text.Any(Open)) return line;
        if (line.Words.Count == 0)
        {
            var inside = Mask(line.Text);
            if (!inside.Contains(true)) return line;
            var text = Gaps.Replace(Pick(line.Text, inside, false), " ").Trim();
            var aside = Strip(Pick(line.Text, inside, true)).Trim();
            return text.Length == 0
                ? line with { Text = text, Aside = aside, AsideStartMs = line.StartMs, AsideEndMs = line.EndMs }
                : line with { Text = text, Aside = aside };
        }
        // A word may straddle a bracket; its time is shared by visible characters.
        var all = string.Concat(line.Words.Select(w => w.Text));
        var mask = Mask(all);
        if (!mask.Contains(true)) return line;
        var main = new List<LyricWord>();
        var asides = new List<LyricWord>();
        var offset = 0;
        foreach (var w in line.Words)
        {
            var runs = new List<(bool Aside, StringBuilder Text)>();
            for (var k = 0; k < w.Text.Length; k++)
            {
                var a = mask[offset + k];
                if (runs.Count == 0 || runs[^1].Aside != a) runs.Add((a, new StringBuilder()));
                runs[^1].Text.Append(w.Text[k]);
            }
            offset += w.Text.Length;
            var weights = runs.Select(r => r.Text.ToString().Count(c => !char.IsWhiteSpace(c) && !Open(c) && !Close(c))).ToList();
            var total = Math.Max(1, weights.Sum());
            var start = w.StartMs;
            for (var i = 0; i < runs.Count; i++)
            {
                var duration = w.DurationMs * weights[i] / total;
                var raw = runs[i].Text.ToString();
                var t = runs[i].Aside ? Strip(raw) : raw;
                if (t.Trim().Length > 0)
                {
                    var word = new LyricWord(t, start, duration);
                    (runs[i].Aside ? asides : main).Add(word);
                }
                else if (!runs[i].Aside && t.Length > 0 && main.Count > 0)
                {
                    main[^1] = main[^1] with { Text = main[^1].Text + t };
                }
                start += duration;
            }
        }
        if (asides.Count == 0) return line;
        var outLine = line with { Aside = Join(asides), AsideWords = asides, Text = Join(main), Words = main };
        return main.Count == 0 ? outLine with { AsideStartMs = line.StartMs, AsideEndMs = line.EndMs } : outLine;
    }

    private static bool Wordy(char c) => char.IsLetterOrDigit(c) && !Chars.IsIdeographic(c);

    private static string Join(IEnumerable<LyricWord> words)
    {
        var s = new StringBuilder();
        foreach (var w in words)
        {
            if (s.Length > 0 && w.Text.Length > 0 && Wordy(s[^1]) && Wordy(w.Text[0])) s.Append(' ');
            s.Append(w.Text);
        }
        return Gaps.Replace(s.ToString(), " ").Trim();
    }

    /// <summary>A standalone bracketed row joins the sung row before it, keeping its own timing.</summary>
    public static List<LyricLine> Attach(IEnumerable<LyricLine> lines)
    {
        var output = new List<LyricLine>();
        foreach (var line in lines)
        {
            var standalone = line.Text.Trim().Length == 0 && line.Aside.Trim().Length > 0;
            if (standalone && output.Count > 0 && output[^1].Text.Trim().Length > 0)
            {
                var p = output[^1];
                var start = line.AsideStartMs >= 0 ? line.AsideStartMs : line.StartMs;
                var end = line.AsideEndMs >= 0 ? line.AsideEndMs : line.EndMs;
                output[^1] = p with
                {
                    Aside = string.Join(" ", new[] { p.Aside, line.Aside }.Where(x => x.Length > 0)),
                    AsideWords = [.. p.AsideWords, .. line.AsideWords],
                    AsideStartMs = p.AsideStartMs < 0 ? start : p.AsideStartMs,
                    AsideEndMs = end,
                    EndMs = Math.Max(p.EndMs, end),
                };
            }
            else if (standalone)
            {
                output.Add(new LyricLine(line.StartMs, line.EndMs, $"({line.Aside})", []) { Translation = line.Translation });
            }
            else
            {
                output.Add(line);
            }
        }
        return output;
    }
}

/// <summary>A stretch with no singing, shown as three dots; AfterLine is -1 for the intro.</summary>
public sealed record LyricGap(int StartMs, int EndMs, int AfterLine)
{
    public double Progress(int pos) => Math.Clamp((double)(pos - StartMs) / Math.Max(1, EndMs - StartMs), 0, 1);

    public static List<LyricGap> Of(IReadOnlyList<LyricLine> lines)
    {
        var gaps = new List<LyricGap>();
        if (lines.Count == 0) return gaps;
        if (lines[0].StartMs >= 5000) gaps.Add(new LyricGap(0, lines[0].StartMs, -1));
        var sustained = int.MinValue;
        for (var i = 0; i < lines.Count - 1; i++)
        {
            if (MeasuredEnd(lines[i]) is not { } end) break;
            sustained = Math.Max(sustained, Math.Max(end, lines[i].StartMs));
            var next = lines[i + 1].StartMs;
            if (next == lines[i].StartMs) continue;
            if (next - sustained > 3000) gaps.Add(new LyricGap(sustained, next, i));
        }
        return gaps;
    }

    private static int? MeasuredEnd(LyricLine line)
    {
        static int? End(IEnumerable<LyricWord> w)
        {
            var ends = w.Where(x => x.Text.Trim().Length > 0).Select(x => x.EndMs).ToList();
            return ends.Count == 0 ? null : ends.Max();
        }
        if (!line.TimedWords || End(line.Words) is not { } main) return null;
        if (line.Aside.Length == 0) return main;
        int? own = line.AsideStartMs >= 0 && line.AsideEndMs > line.AsideStartMs ? line.AsideEndMs : null;
        if ((End(line.AsideWords) ?? own) is not { } a) return null;
        return Math.Max(main, a);
    }
}

/// <summary>A song's lyrics; a port of <c>apple/GluSpot/Lyrics/Lyrics.swift</c> (yrc and LRC; TTML and QRC
/// come with the other lyric sources).</summary>
public sealed class LyricSheet(IReadOnlyList<LyricLine> lines)
{
    public IReadOnlyList<LyricLine> Lines { get; } = lines;
    public static LyricSheet Empty { get; } = new([]);
    public bool WordTimed => Lines.Any(l => l.TimedWords);

    /// <summary>The line playing at <paramref name="pos"/>, or -1 before the first.</summary>
    public int IndexAt(int pos)
    {
        int lo = 0, hi = Lines.Count - 1, found = -1;
        while (lo <= hi)
        {
            var mid = (lo + hi) / 2;
            if (Lines[mid].StartMs <= pos) { found = mid; lo = mid + 1; } else hi = mid - 1;
        }
        return found;
    }

    private static readonly Regex TimedLine = new(@"^\[(\d+),(\d+)\](.*)$", RegexOptions.Compiled);
    // A word's text runs to the next timing tag, so sung brackets survive.
    private static readonly Regex YrcWord = new(@"\((\d+),(\d+),\d+\)((?:(?!\(\d+,\d+,\d+\)).)*)", RegexOptions.Compiled);
    private static readonly Regex LrcTime = new(@"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]", RegexOptions.Compiled);
    private static readonly Regex Staff = new(@"^([^:：=\n]{1,24})[:：=]\s*(\S.*)$", RegexOptions.Compiled);
    private static readonly Regex Sentence = new("^(?:我|你|他|她|它|我们|你们|他们|她们).+|(?:鼓起|勇气|记得|记住|想起|告诉|因为|所以|如果|但是|曾经|永远|说道|说过|说着|说$)", RegexOptions.Compiled);
    private static readonly Regex Punctuation = new(@"[，。！？；…!?;{}\[\]()（）]", RegexOptions.Compiled);
    private static readonly Regex Credit = new(@"^\s*(作词|作曲|编曲|制作人|混音|母带|和声|录音|监制|出品|Lyricist|Composer|Arranger|Producer)\s*[:：]", RegexOptions.Compiled | RegexOptions.IgnoreCase);
    private static readonly HashSet<string> Pronouns = ["我", "你", "他", "她", "它", "我们", "你们", "他们", "她们", "咱", "咱们"];
    private static readonly Regex OddSpaces = new("[ -   ]", RegexOptions.Compiled);
    private static readonly char[] Newlines = ['\n', '\r'];

    public static bool IsCredit(string text)
    {
        var m = Staff.Match(text.Trim());
        if (!m.Success) return Credit.IsMatch(text);
        var label = m.Groups[1].Value.Trim();
        if (label.Length == 0 || Punctuation.IsMatch(label) || Sentence.IsMatch(label) || Pronouns.Contains(label)) return false;
        return label.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length <= 4;
    }

    public static List<LyricLine> WithoutCredits(IReadOnlyList<LyricLine> lines)
    {
        bool TitleRow(int i) => i < 2 && lines[i].Text.Contains(" - ", StringComparison.Ordinal) && !lines[i].TimedWords;
        int start = 0, end = lines.Count;
        while (start < lines.Count && (IsCredit(lines[start].Text) || TitleRow(start))) start++;
        while (end > start && IsCredit(lines[end - 1].Text)) end--;
        return lines.Skip(start).Take(end - start).ToList();
    }

    /// <summary>Richest timing first: yrc, then line LRC; the translation joins the nearest line.</summary>
    public static LyricSheet Parse(LyricSource raw)
    {
        var yrc = ParseYrc(OddSpaces.Replace(raw.Yrc, " "));
        var baseLines = yrc.Any(l => l.TimedWords) ? yrc : ParseLrc(OddSpaces.Replace(raw.Lrc, " "));
        var translations = ParseLrc(OddSpaces.Replace(raw.Translation, " "));
        for (var i = 0; i < baseLines.Count; i++)
        {
            var at = baseLines[i].StartMs;
            var best = translations.OrderBy(t => Math.Abs(t.StartMs - at)).FirstOrDefault();
            if (best is not null && Math.Abs(best.StartMs - at) <= 1200) baseLines[i] = baseLines[i] with { Translation = best.Text };
        }
        return new LyricSheet(WithoutCredits(Asides.Attach(baseLines.Select(Asides.Split))));
    }

    public static List<LyricLine> ParseYrc(string text)
    {
        var output = new List<LyricLine>();
        foreach (var raw in text.Split(Newlines))
        {
            var m = TimedLine.Match(raw.Trim());
            if (!m.Success || !int.TryParse(m.Groups[1].Value, out var start) || !int.TryParse(m.Groups[2].Value, out var duration)) continue;
            var words = new List<LyricWord>();
            foreach (Match w in YrcWord.Matches(m.Groups[3].Value))
            {
                if (w.Groups[3].Value.Length == 0 || !int.TryParse(w.Groups[1].Value, out var s) || !int.TryParse(w.Groups[2].Value, out var d)) continue;
                words.Add(new LyricWord(w.Groups[3].Value, s, d));
            }
            var joined = string.Concat(words.Select(x => x.Text)).Trim();
            if (joined.Length > 0) output.Add(new LyricLine(start, start + duration, joined, words));
        }
        return output.OrderBy(l => l.StartMs).ToList();
    }

    public static List<LyricLine> ParseLrc(string text)
    {
        var stamped = new List<(int Ms, string Text)>();
        foreach (var raw in text.Split(Newlines))
        {
            var line = raw.Trim();
            if (line.StartsWith('{')) continue;
            var times = LrcTime.Matches(line);
            if (times.Count == 0) continue;
            var last = times[^1];
            var body = line[(last.Index + last.Length)..].Trim();
            foreach (Match t in times)
            {
                var frac = t.Groups[3].Value;
                var ms = frac.Length == 0 ? 0 : int.Parse(frac.PadRight(3, '0')[..3], CultureInfo.InvariantCulture);
                stamped.Add((int.Parse(t.Groups[1].Value, CultureInfo.InvariantCulture) * 60_000
                    + int.Parse(t.Groups[2].Value, CultureInfo.InvariantCulture) * 1000 + ms, body));
            }
        }
        stamped = stamped.OrderBy(s => s.Ms).ToList();
        var output = new List<LyricLine>();
        for (var i = 0; i < stamped.Count; i++)
        {
            if (stamped[i].Text.Length == 0) continue;
            var end = i + 1 < stamped.Count ? stamped[i + 1].Ms : stamped[i].Ms + 5000;
            output.Add(new LyricLine(stamped[i].Ms, end, stamped[i].Text, []));
        }
        return output;
    }
}
