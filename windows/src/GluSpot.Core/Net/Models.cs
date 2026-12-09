using System.Text.Json.Nodes;

namespace GluSpot.Core.Net;

/// <summary>A song as the app shows and queues it (<c>Song</c> in the Apple app).</summary>
public sealed record Song(
    string Id,
    string Title,
    string Artist,
    string Album,
    string ArtworkUrl,
    int DurationMs,
    bool? Playable = null,
    string ArtistId = "",
    string AlbumId = "");

/// <summary>An artist's head: name, picture and how much they have (ArtistInfo in Artists.swift).</summary>
public sealed record ArtistInfo(string Id, string Name, string Avatar, IReadOnlyList<string> Alias, int SongCount, int AlbumCount);

/// <summary>An album as an artist's page lists it.</summary>
public sealed record Album(string Id, string Name, string ArtworkUrl, long PublishTime, int Size);

public sealed record Playlist(string Id, string Title, string ArtworkUrl, int TrackCount, bool Owned);

public sealed record Account(string UserId, string Nickname, string AvatarUrl);

/// <summary>A playable address. <c>Trial</c> is set when the service only gives a preview. <c>Headers</c>: what the
/// server wants sent with every request (Bilibili's). <c>Via</c>: the platform it came from when not the song's own.</summary>
public sealed record AudioStream(Uri Url, string Level, int Bitrate, string Type, bool Trial,
    IReadOnlyDictionary<string, string>? Headers = null, string Via = "");

public enum QrState { Waiting, Scanned, Confirmed, Expired }

public sealed class NcmException(string code, string message) : Exception(message)
{
    public string Code { get; } = code;
}

public static class Art
{
    /// <summary>A cover at about <paramref name="px"/> square; NetEase's image server takes ?param=WxH.</summary>
    public static string Sized(string url, int px) =>
        string.IsNullOrEmpty(url) ? "" :
        url.Contains("music.126.net", StringComparison.Ordinal) && !url.Contains('?') ? $"{url}?param={px}y{px}" : url;

    public static string Https(string url) =>
        url == "null" ? "" : url.StartsWith("http://", StringComparison.Ordinal) ? "https://" + url[7..] : url;
}

/// <summary>Forgiving readers over parsed JSON: a missing or differently typed field reads as empty,
/// as the Swift <c>Json</c> helpers do.</summary>
public static class JsonRead
{
    /// <summary>Parses JSON the way JavaScript, Swift and Android do: when an object repeats a key, the
    /// last value wins. <c>JsonNode.Parse</c> accepts such text but throws <see cref="ArgumentException"/>
    /// on the first lookup into that object, and NetEase does send repeated keys (recommended playlists
    /// with two "creator" fields).</summary>
    /// <exception cref="System.Text.Json.JsonException">The text is not JSON.</exception>
    public static JsonNode? Parse(string text)
    {
        using var document = System.Text.Json.JsonDocument.Parse(text);
        return Copy(document.RootElement);
    }

    private static JsonNode? Copy(System.Text.Json.JsonElement element)
    {
        switch (element.ValueKind)
        {
            case System.Text.Json.JsonValueKind.Object:
                var obj = new JsonObject();
                foreach (var property in element.EnumerateObject())
                {
                    obj[property.Name] = Copy(property.Value);
                }
                return obj;
            case System.Text.Json.JsonValueKind.Array:
                var array = new JsonArray();
                foreach (var item in element.EnumerateArray())
                {
                    array.Add(Copy(item));
                }
                return array;
            case System.Text.Json.JsonValueKind.Null:
            case System.Text.Json.JsonValueKind.Undefined:
                return null;
            default:
                return JsonValue.Create(element.Clone());
        }
    }

    public static JsonObject Obj(this JsonNode? node, string key) => node?[key] as JsonObject ?? [];

    public static IEnumerable<JsonObject> List(this JsonNode? node, string key) =>
        (node?[key] as JsonArray)?.OfType<JsonObject>() ?? [];

    public static string Str(this JsonNode? node, string key)
    {
        if (node?[key] is not JsonValue v) return "";
        if (v.TryGetValue(out string? s)) return s ?? "";
        if (v.TryGetValue(out long l)) return l.ToString(System.Globalization.CultureInfo.InvariantCulture);
        if (v.TryGetValue(out int i)) return i.ToString(System.Globalization.CultureInfo.InvariantCulture);
        if (v.TryGetValue(out double d)) return d.ToString(System.Globalization.CultureInfo.InvariantCulture);
        if (v.TryGetValue(out bool b)) return b ? "true" : "false";
        return "";
    }

    public static long Long(this JsonNode? node, string key, long fallback = 0)
    {
        if (node?[key] is not JsonValue v) return fallback;
        if (v.TryGetValue(out long l)) return l;
        if (v.TryGetValue(out int i)) return i;
        if (v.TryGetValue(out double d)) return (long)d;
        if (v.TryGetValue(out string? s) && long.TryParse(s, out var p)) return p;
        return fallback;
    }

    public static int Int(this JsonNode? node, string key, int fallback = 0) => (int)node.Long(key, fallback);

    public static bool Present(this JsonNode? node, string key) => node?[key] is not null;
}

/// <summary>NetEase's quality levels and their names (Quality).</summary>
public static class Quality
{
    public static readonly (string Key, string Label)[] Levels =
    [
        ("standard", "标准"), ("higher", "较高"), ("exhigh", "极高"), ("lossless", "无损"), ("hires", "Hi-Res"),
        ("jyeffect", "高清环绕声"), ("sky", "沉浸环绕声"), ("jymaster", "超清母带"),
    ];

    public static string Label(string key) => key == "bili" ? "哔哩哔哩" : Array.Find(Levels, l => l.Key == key).Label ?? key;
}

/// <summary>The search field's drop-down: whole search words, then singers, songs and albums.</summary>
public sealed record SearchSuggestions(IReadOnlyList<string> Words, IReadOnlyList<ArtistInfo> Artists, IReadOnlyList<SuggestedSong> Songs, IReadOnlyList<SuggestedAlbum> Albums);

public sealed record SuggestedSong(string Id, string Title, string Artist);

public sealed record SuggestedAlbum(string Id, string Name, string Artist);

/// <summary>An artist's video (apple Artists.swift Mv): its 16:9 still and length.</summary>
public sealed record Mv(string Id, string Name, string Still, int DurationMs);

/// <summary>The artist page's header picture and what the artist does (歌手、词曲作者 …).</summary>
public sealed record ArtistHead(string Cover, IReadOnlyList<string> Roles);
