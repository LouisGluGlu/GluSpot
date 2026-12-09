using System.Collections.Immutable;
using System.Text.Json;
using GluSpot.Core.Library;
using GluSpot.Core.Net;

namespace GluSpot.App;

public enum MatchState { Waiting, Working, Exact, Likely, None }

/// <summary>What a song of an imported list could be: a song on a platform, with how sure.</summary>
public sealed record MatchOption(string Platform, Song Song, int Score);

/// <summary>One song of a list being brought in, and what was found for it (apple ImportCenter MatchRow).</summary>
public sealed class MatchRow(int n, Song track)
{
    public int N { get; } = n;
    public Song Track { get; } = track;
    public MatchState State { get; set; } = MatchState.Waiting;
    public MatchOption? Pick { get; set; }
    public IReadOnlyList<MatchOption> Options { get; set; } = [];
    /// <summary>Where it already is here ("" nowhere): a GluSpot playlist's name, or 播放历史.</summary>
    public string InLibrary { get; set; } = "";
    public bool Skip { get; set; }
    public string Art => Track.ArtworkUrl.Length > 0 ? Track.ArtworkUrl : Pick?.Song.ArtworkUrl ?? "";

    public static string Label(MatchState s) => s switch
    {
        MatchState.Waiting => "等待", MatchState.Working => "匹配中", MatchState.Exact => "已匹配", MatchState.Likely => "相似", _ => "未找到",
    };
}

/// <summary>A list read and being looked at: match, ready, stored.</summary>
public sealed class ImportSession
{
    public ImportedList List { get; }
    public List<MatchRow> Rows { get; }
    public int Done { get; set; }
    public string Phase { get; set; } = "match";
    public string StoredId { get; set; } = "";
    public CancellationTokenSource Job { get; } = new();
    public string Key { get; } = Guid.NewGuid().ToString("N")[..10];

    /// <summary>Something about it changed (a song matched, the phase moved).</summary>
    public event Action? Changed;

    public ImportSession(ImportedList list)
    {
        List = list;
        Rows = list.Songs.Select((s, i) => new MatchRow(i, s)).ToList();
    }

    public int Count(params MatchState[] s) => Rows.Count(r => s.Contains(r.State));
    public void Touch() => Changed?.Invoke();
}

/// <summary>What an import brought, kept so the list can be found again from the import page.</summary>
public sealed record ImportRecord(string GsId, string Name, string Platform, string Url, long At, int Count);

/// <summary>导入歌单 (apple ImportCenter): reading lists, finding each song on the signed-in platforms, and storing
/// them as GluSpot playlists. Songs found nowhere are kept by name and looked for again when they come up to play.</summary>
public static class ImportCenter
{
    public static List<ImportSession> Sessions { get; } = [];
    /// <summary>What is being read now, "" when nothing is.</summary>
    public static string Reading { get; private set; } = "";
    public static List<string> Errors { get; } = [];
    public static event Action? Changed;

    private static readonly string File = Path.Combine(Path.GetDirectoryName(GluSpot.Windows.AppFolders.SettingsFile)!, "import-records.json");
    private static List<ImportRecord>? _records;

    public static List<ImportRecord> Records
    {
        get
        {
            if (_records is not null) return _records;
            try { _records = System.IO.File.Exists(File) ? JsonSerializer.Deserialize<List<ImportRecord>>(System.IO.File.ReadAllText(File)) ?? [] : []; }
            catch (Exception e) { CrashLog.Write("import records", e); _records = []; }
            return _records;
        }
    }

    public static bool Alive(ImportRecord r) => Gs.Store.List(r.GsId)?.Alive == true;

    private static void Save()
    {
        try { System.IO.File.WriteAllText(File, JsonSerializer.Serialize(Records)); }
        catch (Exception e) { CrashLog.Write("import records save", e); }
    }

    private static void Say() => Changed?.Invoke();

    public static string Code(string name) => name switch
    {
        "网易云音乐" => "netease", "QQ 音乐" => "qq", "汽水音乐" => "soda", "酷狗音乐" => "kugou", "酷我音乐" => "kuwo",
        "Apple Music" => "apple", "Spotify" => "spotify", _ => "file",
    };

    public static string PlatformName(string p) => p == "qq" ? "QQ 音乐" : "网易云";

    // Reading

    /// <summary>Pasted text: its links are read; without any, it is a list of songs. The session made at once, if any.</summary>
    public static async Task<ImportSession?> ReadAsync(string text)
    {
        Errors.Clear();
        // The text box ends its lines with a lone CR.
        text = text.Replace("\r\n", "\n").Replace('\r', '\n');
        var links = PlaylistImport.Links(text);
        if (links.Count == 0)
        {
            var t = PlaylistImport.Text(text);
            if (text.Contains("://") && t.Songs.Count < 2) { Errors.Add("没有认出歌单链接。支持汽水、网易云、QQ 音乐、酷狗、酷我的分享链接"); Say(); return null; }
            return t.Songs.Count == 0 ? null : Start(new ImportSession(t));
        }
        ImportSession? first = null;
        foreach (var u in links)
        {
            Reading = PlaylistImport.Platform(u) ?? "";
            Say();
            var began = DateTime.Now;
            try
            {
                var l = await ImportSources.LinkAsync(u, App.Netease);
                // Long enough to be seen.
                var left = 0.9 - (DateTime.Now - began).TotalSeconds;
                if (left > 0) await Task.Delay(TimeSpan.FromSeconds(left));
                first ??= Start(new ImportSession(l));
            }
            catch (Exception e) when (e is NcmException or HttpRequestException or TaskCanceledException)
            {
                Errors.Add($"{PlaylistImport.Platform(u)}：{(e is NcmException ? e.Message : "网络没有回应")}");
            }
        }
        Reading = "";
        Say();
        return first;
    }

    public static ImportSession? ReadFile(string name, string text)
    {
        Errors.Clear();
        var lists = PlaylistImport.File(name, text).Where(l => l.Songs.Count > 0).ToList();
        if (lists.Count == 0) { Errors.Add("这个文件里没有认出歌曲"); Say(); }
        ImportSession? first = null;
        foreach (var l in lists) first ??= Start(new ImportSession(l));
        return first;
    }

    private static ImportSession Start(ImportSession s)
    {
        foreach (var o in Sessions.Where(o => s.List.Url.Length > 0 && o.List.Url == s.List.Url && o.Phase != "stored").ToList()) Drop(o);
        Sessions.Insert(0, s);
        Say();
        _ = Match(s);
        return s;
    }

    public static void Drop(ImportSession s)
    {
        s.Job.Cancel();
        Sessions.Remove(s);
        Say();
    }

    // Matching

    private static Dictionary<string, string> Library()
    {
        var output = new Dictionary<string, string>();
        foreach (var e in App.History.Entries) output[GsSong.KeyOf(e.Song.Title, e.Song.Artist)] = "播放历史";
        foreach (var p in Gs.Store.Live) foreach (var s in p.LiveSongs) output[s.Key] = p.Name;
        return output;
    }

    private static MatchState StateOf(MatchOption? o) => o is null ? MatchState.None : o.Score >= TrackMatch.Exact ? MatchState.Exact : MatchState.Likely;

    private static async Task Match(ImportSession s)
    {
        var ct = s.Job.Token;
        var have = Library();
        var on = new List<string>();
        if (App.Account is not null) on.Add("netease");
        if (App.QqAccount is not null) on.Add("qq");
        if (on.Count == 0) on.Add("netease");
        // Plain text may be 歌名 - 歌手 or the other way round.
        var unsure = s.List.Platform == "文本";
        // Ten songs or more always get their moment, even when every answer is at hand.
        var pace = s.Rows.Count >= 10 ? Math.Min(220, Math.Max(12, 2600 / s.Rows.Count)) : 0;
        var running = new Dictionary<Task<IReadOnlyList<MatchOption>>, int>();
        var next = 0;
        void Take()
        {
            var i = next++;
            s.Rows[i].State = MatchState.Working;
            var t = s.Rows[i].Track;
            running[Task.Run(() => Options(t, unsure, on, ct))] = i;
        }
        try
        {
            while (next < Math.Min(4, s.Rows.Count)) Take();
            s.Touch();
            while (running.Count > 0)
            {
                var done = await Task.WhenAny(running.Keys);
                var i = running[done];
                running.Remove(done);
                ct.ThrowIfCancellationRequested();
                if (pace > 0) await Task.Delay(pace, ct);
                var options = await done;
                var best = options.FirstOrDefault() is { } o && o.Score >= TrackMatch.Likely ? o : null;
                var r = s.Rows[i];
                r.Options = options;
                r.Pick = best;
                r.State = StateOf(best);
                r.InLibrary = have.GetValueOrDefault(GsSong.KeyOf(r.Track.Title, r.Track.Artist))
                    ?? (unsure ? have.GetValueOrDefault(GsSong.KeyOf(r.Track.Artist, r.Track.Title)) ?? "" : "");
                s.Done++;
                if (next < s.Rows.Count) Take();
                s.Touch();
            }
            s.Phase = "ready";
            s.Touch();
            Say();
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { CrashLog.Write("import match", e); }
    }

    /// <summary>Candidates on the platforms, surest first.</summary>
    private static async Task<IReadOnlyList<MatchOption>> Options(Song t, bool unsure, IReadOnlyList<string> on, CancellationToken ct)
    {
        // A song its list already names on a platform is that song.
        if (!t.Id.StartsWith("import:", StringComparison.Ordinal) && t.Id.Length > 0)
            return new[] { new MatchOption(QqIds.IsQq(t.Id) ? "qq" : "netease", t, 100) };
        var output = new Dictionary<string, MatchOption>();
        void Add(string p, IReadOnlyList<Song> songs)
        {
            foreach (var x in songs)
            {
                var sc = TrackMatch.Score(t.Title, t.Artist, t.DurationMs, x.Title, x.Artist, x.DurationMs);
                if (unsure) sc = Math.Max(sc, TrackMatch.Score(t.Artist, t.Title, t.DurationMs, x.Title, x.Artist, x.DurationMs));
                var key = $"{p}:{x.Id}";
                if (sc > 0 && sc > (output.TryGetValue(key, out var had) ? had.Score : -1)) output[key] = new MatchOption(p, x, sc);
            }
        }
        int Best() => output.Count == 0 ? 0 : output.Values.Max(o => o.Score);
        var full = (t.Title + " " + t.Artist.Replace("/", " ")).Trim();
        var shortQuery = (TrackMatch.Core(t.Title) + " " + (t.Artist.Split(['/', ',', '、', '&'], StringSplitOptions.RemoveEmptyEntries).FirstOrDefault()?.Trim() ?? "")).Trim();
        foreach (var p in on)
        {
            foreach (var q in new[] { full, shortQuery }.Distinct().OrderByDescending(q => q.Length))
            {
                ct.ThrowIfCancellationRequested();
                try { Add(p, p == "qq" ? await App.Qq.SearchAsync(q, ct) : await App.Netease.SearchAsync(q, ct)); }
                catch (Exception e) when (e is NcmException or HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested) { }
                if (Best() >= TrackMatch.Exact) goto done;
            }
        }
        done:
        return output.Values.OrderByDescending(o => o.Score).Take(6).ToList();
    }

    public static void Choose(ImportSession s, int n, MatchOption? o)
    {
        var r = s.Rows[n];
        r.Pick = o;
        r.State = StateOf(o);
        r.Skip = false;
        s.Touch();
    }

    public static void SkipRow(ImportSession s, int n, bool on)
    {
        s.Rows[n].Skip = on;
        s.Touch();
    }

    // Storing

    /// <summary>Puts the songs into a GluSpot playlist: the one this link went into before, else a new one (which taking
    /// back removes). False when nothing was stored.</summary>
    public static bool Store(ImportSession s)
    {
        if (s.Phase is "stored") return false;
        if (s.Phase != "ready") s.Job.Cancel();
        var now = GsClock.Now();
        var rows = s.Rows.Where(r => !r.Skip).ToList();
        if (rows.Count == 0) return false;
        var songs = rows.Select((r, i) =>
        {
            var o = r.Pick;
            // A found song is stored under its platform's own names (text lists may have them swapped); one found nowhere
            // keeps no id, and is looked for by name when it comes up to play.
            var title = o is null ? r.Track.Title : o.Song.Title;
            var artist = o is null ? r.Track.Artist : o.Song.Artist;
            var album = r.Track.Album.Length > 0 ? r.Track.Album : o?.Song.Album ?? "";
            var ms = r.Track.DurationMs > 0 ? r.Track.DurationMs : o?.Song.DurationMs ?? 0;
            var ids = o is null ? ImmutableDictionary<string, string>.Empty : ImmutableDictionary<string, string>.Empty.Add(o.Platform, o.Song.Id);
            return new GsSong(GsSong.KeyOf(title, artist), title, artist, album, ms, r.Art) { Ids = ids, AddedAt = now - i };
        }).ToList();
        var same = Records.FirstOrDefault(r => s.List.Url.Length > 0 && r.Url == s.List.Url && Alive(r))?.GsId;
        var fresh = same is null;
        var id = same ?? Gs.Store.Create(s.List.Name);
        if (fresh)
        {
            Gs.Store.AddAll(id, songs);
            Gs.Undo.Push(new UndoStep(now, "import", $"导入「{s.List.Name}」", id) { Made = [id] });
        }
        else Gs.Noted("import", id, $"更新「{s.List.Name}」", () => Gs.Store.AddAll(id, songs));
        Records.RemoveAll(r => r.GsId == id || (s.List.Url.Length > 0 && r.Url == s.List.Url));
        Records.Insert(0, new ImportRecord(id, s.List.Name, s.List.Platform, s.List.Url, now, rows.Count));
        Save();
        s.StoredId = id;
        s.Phase = "stored";
        s.Touch();
        Say();
        return true;
    }

    public static void Forget(ImportRecord r)
    {
        Records.Remove(r);
        Save();
        Say();
    }
}
