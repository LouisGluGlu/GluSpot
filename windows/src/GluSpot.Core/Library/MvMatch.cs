using GluSpot.Core.Net;

namespace GluSpot.Core.Library;

/// <summary>Which MVs are the songs' own videos, going by their names, and whose they are (apple Artists.swift MvMatch).</summary>
public static class MvMatch
{
    private static readonly string[] Not =
    [
        "live", "现场", "演唱会", "直播", "采访", "访谈", "面对面", "花絮", "幕后", "制作特辑", "特辑", "预告", "彩排", "饭拍", "舞台", "vlog",
        "访问", "专访", "拜年", "making", "祝福", "reaction", "综艺", "节目", "电台", "dance practice", "练习室", "cover", "片段", "teaser", "behind",
    ];

    /// <summary>A song's own video, not a live show, an interview or a trailer.</summary>
    public static bool Own(Mv mv)
    {
        var n = mv.Name.ToLowerInvariant();
        return !Not.Any(n.Contains);
    }

    private static string Key(string t) => Charts.Norm(Charts.CoreTitle(t));

    /// <summary>The video of the song with this title.</summary>
    public static Mv? Of(string title, IEnumerable<Mv> mvs)
    {
        var k = Key(title);
        if (k.Length == 0) return null;
        var all = mvs.Where(Own).ToList();
        return all.FirstOrDefault(m => Key(m.Name) == k)
            ?? all.FirstOrDefault(m => { var n = Key(m.Name); return n.Length >= 2 && (n.StartsWith(k, StringComparison.Ordinal) || k.StartsWith(n, StringComparison.Ordinal)); });
    }

    /// <summary>The song a video is of.</summary>
    public static Song? Song(Mv mv, IEnumerable<Song> songs)
    {
        var k = Key(mv.Name);
        if (k.Length == 0) return null;
        var list = songs.ToList();
        return list.FirstOrDefault(s => Key(s.Title) == k)
            ?? list.FirstOrDefault(s => { var t = Key(s.Title); return t.Length >= 2 && (k.StartsWith(t, StringComparison.Ordinal) || t.StartsWith(k, StringComparison.Ordinal)); });
    }

    /// <summary>Where its most striking five seconds start: the song's chorus, later by as much as the video is clearly
    /// longer (many open with a story); the middle without one.</summary>
    public static int Start(Mv mv, int songMs, int? chorus)
    {
        var middle = Math.Max(0, mv.DurationMs / 2 - 2500);
        if (chorus is not { } c) return middle;
        var extra = mv.DurationMs - songMs;
        var at = extra > 6000 ? c + extra : c;
        return at + 5000 > mv.DurationMs || at < 0 ? middle : at;
    }
}
