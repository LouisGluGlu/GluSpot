using System.Collections.Immutable;
using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using GluSpot.Core.Net;

namespace GluSpot.Core.Library;

/// <summary>Milliseconds since 1970, the clock every playlist change is stamped with.</summary>
public static class GsClock
{
    /// <summary>Replaceable in tests.</summary>
    public static Func<long> Now { get; set; } = () => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
}

/// <summary>One song in a GluSpot playlist: what it is, plus the ids it has on the platforms it was met on
/// (GsSong in GsPlaylists.swift). Playing it picks a signed-in platform.</summary>
public sealed record GsSong(string Key, string Title, string Artist, string Album, int DurationMs, string Art)
{
    /// <summary>platform ("netease", "qq") → that platform's song id.</summary>
    public ImmutableDictionary<string, string> Ids { get; init; } = ImmutableDictionary<string, string>.Empty;
    public long AddedAt { get; init; }
    /// <summary>When it was removed (0: never). It is in the playlist while AddedAt &gt; DeletedAt.</summary>
    public long DeletedAt { get; init; }
    /// <summary>The sources (PlSource.Key) that hold it, as of the last time each was read.</summary>
    public ImmutableHashSet<string> From { get; init; } = ImmutableHashSet<string>.Empty;

    public bool Alive => AddedAt > DeletedAt;

    private static readonly Regex Brackets = new(@"[(\[（【].*?[)\]）】]", RegexOptions.Compiled);
    private static readonly Regex Other = new(@"[^\p{L}\p{N}]", RegexOptions.Compiled);

    /// <summary>The identity across platforms and devices: normalised title and first artist.</summary>
    public static string KeyOf(string title, string artist)
    {
        static string Norm(string s) => Other.Replace(Brackets.Replace(s.Normalize(NormalizationForm.FormKC).ToLowerInvariant(), ""), "");
        var first = artist.Split(['/', ',', '、', '&'], StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "";
        return Norm(title) + "|" + Norm(first);
    }

    public static string PlatformOf(string id) => QqIds.IsQq(id) ? "qq" : "netease";

    public static GsSong Of(Song s, long? at = null) => new(KeyOf(s.Title, s.Artist), s.Title, s.Artist, s.Album, s.DurationMs, s.ArtworkUrl)
    {
        Ids = ImmutableDictionary<string, string>.Empty.Add(PlatformOf(s.Id), s.Id),
        AddedAt = at ?? GsClock.Now(),
    };

    public Song ToSong(string id) => new(id, Title, Artist, Album, Art, DurationMs);

    /// <summary>Ids of both, <paramref name="newer"/>'s winning where they differ.</summary>
    public static ImmutableDictionary<string, string> Joined(ImmutableDictionary<string, string> older, ImmutableDictionary<string, string> newer) =>
        newer.Aggregate(older, (d, e) => d.SetItem(e.Key, e.Value));

    public bool Equals(GsSong? o) => o is not null && Key == o.Key && Title == o.Title && Artist == o.Artist && Album == o.Album
        && DurationMs == o.DurationMs && Art == o.Art && AddedAt == o.AddedAt && DeletedAt == o.DeletedAt
        && Ids.Count == o.Ids.Count && Ids.All(e => o.Ids.TryGetValue(e.Key, out var v) && v == e.Value) && From.SetEquals(o.From);

    public override int GetHashCode() => HashCode.Combine(Key, AddedAt, DeletedAt);
}

/// <summary>Where a playlist comes from: one playlist on a platform (the user's account there), or a public link.</summary>
public sealed record PlSource(string Platform, string Id, string Name, string Url = "", string Art = "", int Count = 0, long ReadAt = 0)
{
    public string Key => $"{Platform}:{Id}";
}

/// <summary>One playlist poured into another: kept, so it stays known what a playlist is made of.</summary>
public sealed record PlMerge(long At, string Name, ImmutableList<string> Platforms, int Songs, int Same)
{
    public bool Equals(PlMerge? o) => o is not null && At == o.At && Name == o.Name && Songs == o.Songs && Same == o.Same && Platforms.SequenceEqual(o.Platforms);
    public override int GetHashCode() => HashCode.Combine(At, Name, Songs, Same);
}

public sealed record GsPlaylist(string Id, string Name, long CreatedAt, long UpdatedAt)
{
    public ImmutableList<GsSong> Songs { get; init; } = [];
    public long DeletedAt { get; init; }
    public ImmutableList<PlSource> Sources { get; init; } = [];
    public ImmutableList<PlMerge> Merges { get; init; } = [];

    /// <summary>The platforms it comes from, each once, in order.</summary>
    public IReadOnlyList<string> Platforms => Sources.Select(s => s.Platform).Distinct().ToList();

    /// <summary>The picture it has from its sources: the first account playlist's, else the only link's.</summary>
    public string SourceArt => (Sources.FirstOrDefault(s => s.Url.Length == 0 && s.Art.Length > 0) ?? (Sources.Count == 1 ? Sources[0] : null))?.Art ?? "";

    /// <summary>What is here, or, before its songs were ever read, what the platform says.</summary>
    public int Count => Songs.IsEmpty && Sources.Any(s => s.ReadAt == 0) ? Sources.Sum(s => s.Count) : Songs.Count(s => s.Alive);

    public bool Alive => DeletedAt == 0 || UpdatedAt > DeletedAt;

    /// <summary>Newest first; equals keep their order.</summary>
    public IReadOnlyList<GsSong> LiveSongs => Songs.Select((s, i) => (s, i)).Where(p => p.s.Alive)
        .OrderByDescending(p => p.s.AddedAt).ThenBy(p => p.i).Select(p => p.s).ToList();

    public bool Equals(GsPlaylist? o) => o is not null && Id == o.Id && Name == o.Name && CreatedAt == o.CreatedAt && UpdatedAt == o.UpdatedAt
        && DeletedAt == o.DeletedAt && Songs.SequenceEqual(o.Songs) && Sources.SequenceEqual(o.Sources) && Merges.SequenceEqual(o.Merges);

    public override int GetHashCode() => HashCode.Combine(Id, UpdatedAt);
}

/// <summary>The document's JSON form (the same as Android's and the Mac's, so a WebDAV file is shared) and the merge
/// two copies go through.</summary>
public static class GsDocument
{
    public static string ToJson(IEnumerable<GsPlaylist> lists)
    {
        var root = new JsonObject
        {
            ["app"] = "GluSpot", ["version"] = 1,
            ["playlists"] = new JsonArray(lists.Select(p => (JsonNode)new JsonObject
            {
                ["id"] = p.Id, ["name"] = p.Name, ["createdAt"] = p.CreatedAt, ["updatedAt"] = p.UpdatedAt, ["deletedAt"] = p.DeletedAt,
                ["sources"] = new JsonArray(p.Sources.Select(s => (JsonNode)new JsonObject
                {
                    ["p"] = s.Platform, ["id"] = s.Id, ["name"] = s.Name, ["url"] = s.Url, ["art"] = s.Art, ["n"] = s.Count, ["read"] = s.ReadAt,
                }).ToArray()),
                ["merges"] = new JsonArray(p.Merges.Select(m => (JsonNode)new JsonObject
                {
                    ["at"] = m.At, ["name"] = m.Name, ["p"] = new JsonArray(m.Platforms.Select(x => (JsonNode)x).ToArray()), ["n"] = m.Songs, ["same"] = m.Same,
                }).ToArray()),
                ["songs"] = new JsonArray(p.Songs.Select(s =>
                {
                    var o = new JsonObject
                    {
                        ["key"] = s.Key, ["title"] = s.Title, ["artist"] = s.Artist, ["album"] = s.Album, ["durationMs"] = s.DurationMs, ["art"] = s.Art,
                        ["ids"] = new JsonObject(s.Ids.Select(e => KeyValuePair.Create(e.Key, (JsonNode?)e.Value))),
                        ["addedAt"] = s.AddedAt, ["deletedAt"] = s.DeletedAt,
                    };
                    if (!s.From.IsEmpty) o["from"] = new JsonArray(s.From.Order(StringComparer.Ordinal).Select(x => (JsonNode)x).ToArray());
                    return (JsonNode)o;
                }).ToArray()),
            }).ToArray()),
        };
        return root.ToJsonString(new JsonSerializerOptions { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping });
    }

    private static long L(JsonNode? o, string key) => o?[key] is JsonValue v
        ? v.TryGetValue<long>(out var l) ? l : v.TryGetValue<double>(out var d) ? (long)d : v.TryGetValue<string>(out var s) && long.TryParse(s, out var p) ? p : 0
        : 0;

    private static string S(JsonNode? o, string key) => o?[key] is JsonValue v ? v.TryGetValue<string>(out var s) ? s : v.ToJsonString().Trim('"') : "";

    private static IEnumerable<string> Strings(JsonNode? n) => (n as JsonArray ?? []).Select(x => x is JsonValue v && v.TryGetValue<string>(out var s) ? s : x?.ToJsonString() ?? "");

    public static List<GsPlaylist> FromJson(string text)
    {
        JsonNode? root;
        try { root = JsonNode.Parse(text); }
        catch (JsonException) { return []; }
        var output = new List<GsPlaylist>();
        foreach (var p in root?["playlists"] as JsonArray ?? [])
        {
            if (S(p, "id").Length == 0) continue;
            var songs = (p!["songs"] as JsonArray ?? []).Where(s => S(s, "key").Length > 0).Select(s => new GsSong(S(s, "key"), S(s, "title"), S(s, "artist"), S(s, "album"), (int)L(s, "durationMs"), S(s, "art"))
            {
                Ids = (s!["ids"] as JsonObject ?? []).ToImmutableDictionary(e => e.Key, e => e.Value is JsonValue v && v.TryGetValue<string>(out var x) ? x : e.Value?.ToJsonString() ?? ""),
                AddedAt = L(s, "addedAt"), DeletedAt = L(s, "deletedAt"), From = Strings(s["from"]).ToImmutableHashSet(),
            });
            output.Add(new GsPlaylist(S(p, "id"), S(p, "name"), L(p, "createdAt"), L(p, "updatedAt"))
            {
                Songs = [.. songs], DeletedAt = L(p, "deletedAt"),
                Sources = [.. (p["sources"] as JsonArray ?? []).Select(x => new PlSource(S(x, "p"), S(x, "id"), S(x, "name"), S(x, "url"), S(x, "art"), (int)L(x, "n"), L(x, "read")))],
                Merges = [.. (p["merges"] as JsonArray ?? []).Select(x => new PlMerge(L(x, "at"), S(x, "name"), [.. Strings(x!["p"])], (int)L(x, "n"), (int)L(x, "same")))],
            });
        }
        return output;
    }

    /// <summary>Two copies become one: everything either side has is kept; the later add or removal wins, the later name
    /// wins, and platform ids found on either side are all kept.</summary>
    public static List<GsPlaylist> Merge(IEnumerable<GsPlaylist> a, IEnumerable<GsPlaylist> b)
    {
        var order = new List<string>();
        var by = new Dictionary<string, GsPlaylist>();
        foreach (var p in a.Concat(b))
        {
            if (!by.TryGetValue(p.Id, out var other)) { order.Add(p.Id); by[p.Id] = p; continue; }
            var newer = p.UpdatedAt >= other.UpdatedAt ? p : other;
            var keys = new List<string>();
            var songs = new Dictionary<string, GsSong>();
            foreach (var s in other.Songs.Concat(p.Songs))
            {
                if (!songs.TryGetValue(s.Key, out var o)) { keys.Add(s.Key); songs[s.Key] = s; continue; }
                var b0 = s.AddedAt >= o.AddedAt ? s : o;
                songs[s.Key] = b0 with
                {
                    AddedAt = Math.Max(s.AddedAt, o.AddedAt), DeletedAt = Math.Max(s.DeletedAt, o.DeletedAt),
                    Ids = GsSong.Joined(o.Ids, s.Ids), From = o.From.Union(s.From),
                };
            }
            var srcKeys = new List<string>();
            var src = new Dictionary<string, PlSource>();
            foreach (var x in other.Sources.Concat(p.Sources))
            {
                if (src.TryGetValue(x.Key, out var o)) { if (x.ReadAt > o.ReadAt) src[x.Key] = x; }
                else { srcKeys.Add(x.Key); src[x.Key] = x; }
            }
            var merges = new List<PlMerge>();
            foreach (var m in other.Merges.Concat(p.Merges)) if (!merges.Contains(m)) merges.Add(m);
            by[p.Id] = newer with
            {
                CreatedAt = Math.Min(p.CreatedAt, other.CreatedAt), DeletedAt = Math.Max(p.DeletedAt, other.DeletedAt),
                Songs = [.. keys.Select(k => songs[k])], Sources = [.. srcKeys.Select(k => src[k])],
                Merges = [.. merges.Select((m, i) => (m, i)).OrderBy(x => x.m.At).ThenBy(x => x.i).Select(x => x.m)],
            };
        }
        return order.Select(id => by[id]).ToList();
    }
}

/// <summary>What taking one change back needs: of the playlist that changed, the songs that came in and those altered,
/// as they were; lists made or deleted with it are only named.</summary>
public sealed record UndoStep(long At, string Kind, string Label, string ListId)
{
    public ImmutableList<string> Added { get; init; } = [];
    public ImmutableList<GsSong> Before { get; init; } = [];
    public string? Name { get; init; }
    public ImmutableList<PlSource>? Sources { get; init; }
    public ImmutableList<PlMerge>? Merges { get; init; }
    public ImmutableList<string> Deleted { get; init; } = [];
    public ImmutableList<string> Made { get; init; } = [];
    /// <summary>The tiles' order before it, for a change of order.</summary>
    public ImmutableList<string>? Order { get; init; }
}

/// <summary>The last few changes to the playlists (1 to 5, as the user sets), newest first. Kept in memory for the run.</summary>
public sealed class UndoLog
{
    public const int Most = 5;
    private int _kept = 5;
    public List<UndoStep> Steps { get; private set; } = [];

    public int Limit
    {
        get => _kept;
        set { _kept = Math.Clamp(value, 1, Most); Set(Steps); }
    }

    public event Action? Changed;

    public void Push(UndoStep s) => Set([s, .. Steps]);

    public UndoStep? Pop()
    {
        if (Steps.Count == 0) return null;
        var s = Steps[0];
        Set(Steps.Skip(1).ToList());
        return s;
    }

    private void Set(List<UndoStep> l)
    {
        Steps = l.Take(_kept).ToList();
        Changed?.Invoke();
    }
}
