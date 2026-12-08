using System.Text.RegularExpressions;
using GluSpot.Core.Net;

namespace GluSpot.Core.Library;

/// <summary>A playlist read from a share link, a file or text (ImportedList): its songs as their source names them.
/// A song GluSpot cannot play as it is (anything but NetEase) carries a non-NetEase id and is matched to its
/// NetEase copy when it comes up, as a chart's QQ or 酷狗 entry is.</summary>
public sealed record ImportedList(string Name, string Platform, IReadOnlyList<Song> Songs, int Total, string Url = "")
{
    public string Key => $"import:{Platform}:{Name}:{Url}";
}

/// <summary>The parts of the phone's PlaylistImport that need no network: which service a link is, the links in
/// a share sentence, and songs from text, M3U or CSV.</summary>
public static partial class PlaylistImport
{
    public static readonly IReadOnlyList<(string Name, string[] Hosts)> Hosts =
    [
        ("汽水音乐", ["qishui.douyin.com", "music.douyin.com"]), ("网易云音乐", ["music.163.com", "163cn.tv"]), ("QQ 音乐", ["y.qq.com"]),
        ("酷狗音乐", ["kugou.com"]), ("酷我音乐", ["kuwo.cn"]),
    ];

    public static string? Platform(string url)
    {
        if (!url.StartsWith("http", StringComparison.OrdinalIgnoreCase) || !Uri.TryCreate(url, UriKind.Absolute, out var u)) return null;
        var host = u.Host.ToLowerInvariant();
        return Hosts.FirstOrDefault(h => h.Hosts.Any(x => host == x || host.EndsWith("." + x, StringComparison.Ordinal))).Name;
    }

    /// <summary>A short link that has to be followed to the real page first.</summary>
    public static bool IsShort(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var u)) return false;
        var h = u.Host.ToLowerInvariant();
        return h is "qishui.douyin.com" or "163cn.tv" or "t.kuwo.cn" || CQq().IsMatch(h) || TKugou().IsMatch(h)
            || (h == "m.kugou.com" && !u.AbsolutePath.Contains("playlist") && !u.AbsolutePath.Contains("plist"));
    }

    /// <summary>The links of known services in pasted text (share sentences and all), once each.</summary>
    public static List<string> Links(string text)
    {
        var seen = new HashSet<string>();
        return Url().Matches(text).Select(m => m.Value.TrimEnd(',', '.', ';', '!', '?', '\'', '，', '。'))
            .Where(s => Platform(s) is not null && seen.Add(s)).ToList();
    }

    /// <summary>The first number one of <paramref name="patterns"/> finds in the link (its playlist id).</summary>
    public static string? Id(string url, params string[] patterns)
    {
        var s = Uri.UnescapeDataString(url);
        foreach (var p in patterns)
            if (Regex.Match(s, p) is { Success: true } m && m.Groups.Count > 1) return m.Groups[1].Value;
        return null;
    }

    /// <summary>A song to be matched: its id says it is not NetEase's.</summary>
    public static Song Track(int index, string title, string artist, string album = "", int ms = 0, string art = "") =>
        new($"import:{index}", title.Trim(), artist.Trim(), album.Trim(), art, ms);

    /// <summary>One song per line: "歌名 - 歌手" (numbers in front are dropped).</summary>
    public static ImportedList Text(string text, string name = "导入的歌单")
    {
        var songs = new List<Song>();
        foreach (var raw in text.Split('\n'))
        {
            var line = raw.Trim();
            if (line.Length == 0 || line.Contains("://")) continue;
            var l = Number().Replace(line, "");
            var m = Split().Match(l);
            if (m.Success)
            {
                var a = l[..m.Index].Trim();
                var b = l[(m.Index + m.Length)..].Trim();
                if (a.Length > 0 && b.Length > 0) { songs.Add(Track(songs.Count, a, b)); continue; }
            }
            if (l.Length > 0) songs.Add(Track(songs.Count, l, ""));
        }
        return new ImportedList(name, "文本", songs, songs.Count);
    }

    /// <summary>A CSV (Soundiiz, TuneMyMusic, Exportify…), M3U or plain list; a CSV naming several playlists gives each.</summary>
    public static List<ImportedList> File(string fileName, string raw)
    {
        var text = raw.TrimStart('﻿');
        var b = System.IO.Path.GetFileNameWithoutExtension(fileName).Trim();
        var name = b.Length == 0 ? "导入的歌单" : b;
        var lower = fileName.ToLowerInvariant();
        if (text.TrimStart().StartsWith("#EXTM3U", StringComparison.Ordinal) || lower.EndsWith(".m3u") || lower.EndsWith(".m3u8"))
        {
            var songs = new List<Song>();
            foreach (var l in text.Split('\n').Select(x => x.Trim()).Where(x => x.StartsWith("#EXTINF:", StringComparison.Ordinal)))
            {
                var comma = l.IndexOf(',');
                var info = comma < 0 ? "" : l[(comma + 1)..].Trim();
                var head = (comma < 0 ? l[8..] : l[8..comma]).Trim().Split(' ')[0];
                var ms = double.TryParse(head, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var sec) ? Math.Max(0, (int)(sec * 1000)) : 0;
                var dash = info.IndexOf(" - ", StringComparison.Ordinal);
                if (info.Length == 0) continue;
                songs.Add(dash > 0 ? Track(songs.Count, info[(dash + 3)..], info[..dash], "", ms) : Track(songs.Count, info, "", "", ms));
            }
            return [new ImportedList(name, "文件", songs, songs.Count)];
        }
        var rows = Csv(text);
        var cols = rows.FirstOrDefault()?.Select(c => c.Trim().ToLowerInvariant()).ToList() ?? [];
        int Col(params string[] names) => names.Select(n => cols.IndexOf(n)).FirstOrDefault(i => i >= 0, -1);
        var t = Col("track name", "title", "track", "song", "song name", "name", "歌名", "歌曲", "歌曲名", "标题");
        var ar = Col("artist name(s)", "artist name", "artist", "artists", "歌手", "艺术家", "演唱者");
        if (t < 0 || cols.Count < 2) return [Text(text, name)];
        var al = Col("album name", "album", "专辑");
        var d = Col("duration (ms)", "track duration (ms)", "duration_ms", "duration", "时长");
        var pl = Col("playlist name", "playlist", "歌单");
        static string At(List<string> r, int i) => i >= 0 && i < r.Count ? r[i].Trim() : "";
        static int Ms(string s)
        {
            if (s.Contains(':')) return s.Split(':').Aggregate(0, (acc, p) => acc * 60 + (int.TryParse(p.Trim(), out var v) ? v : 0)) * 1000;
            var x = double.TryParse(s.Trim(), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var y) ? y : 0;
            return (int)(x is >= 1 and <= 10_000 ? x * 1000 : x);
        }
        var order = new List<string>();
        var groups = new Dictionary<string, List<Song>>();
        foreach (var r in rows.Skip(1))
        {
            var title = At(r, t);
            if (title.Length == 0) continue;
            var p = At(r, pl);
            if (!groups.TryGetValue(p, out var g)) { order.Add(p); groups[p] = g = []; }
            g.Add(Track(g.Count, title, ArtistSep().Replace(At(r, ar), " / "), At(r, al), Ms(At(r, d))));
        }
        return order.Select(p => new ImportedList(p.Length == 0 ? name : p, "文件", groups[p], groups[p].Count)).ToList();
    }

    private static List<List<string>> Csv(string text)
    {
        var head = text.Split('\n').FirstOrDefault() ?? "";
        var sep = new[] { ',', ';', '\t' }.MaxBy(c => head.Count(x => x == c));
        var rows = new List<List<string>>();
        var row = new List<string>();
        var cell = new System.Text.StringBuilder();
        var quoted = false;
        for (var i = 0; i < text.Length; i++)
        {
            var c = text[i];
            if (quoted && c == '"' && i + 1 < text.Length && text[i + 1] == '"') { cell.Append('"'); i++; }
            else if (c == '"' && (quoted || cell.Length == 0)) quoted = !quoted;
            else if (!quoted && c == sep) { row.Add(cell.ToString()); cell.Clear(); }
            else if (!quoted && c is '\n' or '\r')
            {
                if (cell.Length > 0 || row.Count > 0) { row.Add(cell.ToString()); rows.Add(row); row = []; }
                cell.Clear();
            }
            else cell.Append(c);
        }
        if (cell.Length > 0 || row.Count > 0) { row.Add(cell.ToString()); rows.Add(row); }
        return rows;
    }

    [GeneratedRegex(@"https?://[A-Za-z0-9._~:/?#@!$&'*+,;=%\-]+")] private static partial Regex Url();
    [GeneratedRegex(@"^c\d*\.y\.qq\.com$")] private static partial Regex CQq();
    [GeneratedRegex(@"^t\d*\.kugou\.com$")] private static partial Regex TKugou();
    [GeneratedRegex(@"^\d{1,4}[.、)）\s]+(?=\S)")] private static partial Regex Number();
    [GeneratedRegex(@"\s+[-–—]\s+|\t|——")] private static partial Regex Split();
    [GeneratedRegex(@"\s*[;,]\s*")] private static partial Regex ArtistSep();
}
