using System.Text.Json.Nodes;
using GluSpot.Core.Net;

namespace GluSpot.Core.Library;

/// <summary>A roaming style NetEase offers (Home.swift RoamMode, from Android Roaming).</summary>
public sealed record RoamMode(string Id, string Label, string Mode, string Sub = "")
{
    public static readonly RoamMode[] Netease =
    [
        new("DEFAULT", "默认", "DEFAULT"), new("FAMILIAR", "熟悉", "FAMILIAR"), new("EXPLORE", "尝鲜", "EXPLORE"),
        new("EXERCISE", "运动", "SCENE_RCMD", "EXERCISE"), new("FOCUS", "专注", "SCENE_RCMD", "FOCUS"),
        new("SLEEP_HELP", "助眠", "SCENE_RCMD", "SLEEP_HELP"), new("RELAX", "放松", "SCENE_RCMD", "RELAX"),
        new("NIGHT_EMO", "深夜 emo", "SCENE_RCMD", "NIGHT_EMO"),
    ];

    public static RoamMode Of(string? id) => Array.Find(Netease, m => m.Id == id) ?? Netease[0];
}

/// <summary>A 私人 DJ voice (音色).</summary>
public sealed record DjVoice(string Id, string Name, bool IsDefault, string Sample);

/// <summary>私人 DJ's introductions (Dj.swift): they play as songs of their own ("dj:&lt;id&gt;"), from the address
/// that came with them, in front of the song they introduce.</summary>
public static class Dj
{
    public const string Prefix = "dj:";
    private static readonly Dictionary<string, string> Urls = [];

    public static bool IsVoice(string? id) => id?.StartsWith(Prefix, StringComparison.Ordinal) == true;

    public static string? Url(string id)
    {
        lock (Urls) return Urls.GetValueOrDefault(id);
    }

    private static void Keep(string id, string url)
    {
        lock (Urls) Urls[id] = url;
    }

    /// <summary>One batch in the service's own order. An introduction is kept only when it names the song right after it.</summary>
    public static List<Song> Batch(IReadOnlyList<JsonObject> resources)
    {
        var songs = new Dictionary<string, Song>();
        foreach (var r in resources)
        {
            if (r.Str("type") != "song") continue;
            var v = r.Obj("value");
            if (v["songData"] is JsonObject data) songs[v.Str("songId")] = NeteaseApi.ParseSong(data);
        }
        var output = new List<Song>();
        for (var i = 0; i < resources.Count; i++)
        {
            var r = resources[i];
            var v = r.Obj("value");
            if (r.Str("type") == "song")
            {
                if (songs.TryGetValue(v.Str("songId"), out var s)) output.Add(s);
                continue;
            }
            if (r.Str("type") != "audio") continue;
            var after = resources.Skip(i + 1).FirstOrDefault(x => x.Str("type") == "song")?.Obj("value").Str("songId");
            if (after is null || !songs.TryGetValue(after, out var next)) continue;
            foreach (var a in v.List("audioList"))
            {
                var ids = (a["introductionRelatedSongIds"] as JsonArray ?? []).Select(x => x?.ToString() ?? "");
                var url = Art.Https(a.Str("audioUrl"));
                if (!ids.Contains(after) || url.Length == 0) continue;
                var label = new string(a.Str("textType").Take(24).ToArray()).Trim();
                var id = Prefix + a.Str("audioId");
                Keep(id, url);
                var seconds = a["duration"] is JsonValue d && d.TryGetValue(out double sec) ? sec : a.Long("duration");
                output.Add(new Song(id, "私人DJ · " + (label.Length == 0 ? "语音" : label), "私人DJ", next.Title, next.ArtworkUrl, (int)(seconds * 1000), true));
            }
        }
        return output;
    }
}
