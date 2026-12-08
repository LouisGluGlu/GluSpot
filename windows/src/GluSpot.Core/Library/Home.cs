using System.Text.Json;
using System.Text.Json.Serialization;

namespace GluSpot.Core.Library;

/// <summary>What a home block shows (apple/GluSpot/Library/Home.swift, HomeSection.Kind).</summary>
public enum HomeKind { Daily, Fm, Recommended, Playlist, Recent, Again, QqRoam, SongChart, ArtistChart }

/// <summary>One block of the home page. <see cref="Account"/> is "netease:&lt;uid&gt;", "qq:&lt;uid&gt;" or "local".</summary>
public sealed record HomeSection(HomeKind Kind, string Account, string Ref = "", string Title = "", string Art = "")
{
    /// <summary>"row" (covers stacked sideways) or "grid" (opens downwards).</summary>
    public string Layout { get; init; } = "row";
    public int W { get; init; } = 4;
    public int H { get; init; } = 2;

    [JsonIgnore] public string Id => $"{JsonNamingPolicy.CamelCase.ConvertName(Kind.ToString())}:{Account}:{Ref}";
    /// <summary>As wide as the grid and as tall as its content.</summary>
    [JsonIgnore] public bool List => Kind is HomeKind.Recommended or HomeKind.Recent or HomeKind.Again;

    [JsonIgnore]
    public string Name => Kind switch
    {
        HomeKind.Daily => "每日推荐",
        HomeKind.Fm => "网易云漫游",
        HomeKind.QqRoam => "QQ 音乐漫游",
        HomeKind.SongChart => "歌曲排行榜",
        HomeKind.ArtistChart => "歌手排行榜",
        HomeKind.Recommended => "推荐歌单",
        HomeKind.Recent => "最近播放",
        HomeKind.Again => "再听一次",
        _ => "歌单 · " + Title,
    };
}

/// <summary>The home page's blocks as the account sees them: defaults, the ones that can be added, and the edits.</summary>
public static class HomeSections
{
    private static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        Converters = { new JsonStringEnumConverter(JsonNamingPolicy.CamelCase) },
    };

    public static string Key(string? userId) => "netease:" + (userId ?? "");

    public static List<HomeSection> Defaults(string? userId)
    {
        var output = new List<HomeSection>();
        if (userId is not null)
        {
            var k = Key(userId);
            output.AddRange([new(HomeKind.Daily, k), new(HomeKind.Fm, k), new(HomeKind.Recommended, k)]);
        }
        output.Add(new(HomeKind.Recent, "local"));
        output.Add(new(HomeKind.Again, "local"));
        return output;
    }

    /// <summary>Blocks of a signed-out account stay saved but hidden.</summary>
    public static List<HomeSection> Live(IEnumerable<HomeSection> sections, string? userId) =>
        sections.Where(s => s.Account == "local" || (userId is not null && s.Account == Key(userId))).ToList();

    public static HomeSection Pin(string userId, string id, string title, string art) => new(HomeKind.Playlist, Key(userId), id, title, art) { W = 2, H = 2 };

    /// <summary>What is not on the page yet: the defaults, the charts when the app has them, and every playlist.</summary>
    public static List<HomeSection> Addable(IReadOnlyList<HomeSection> sections, string? userId, IEnumerable<(string Id, string Title, string Art)> playlists, bool charts)
    {
        var seen = sections.Select(s => s.Id).ToHashSet();
        var all = Defaults(userId).AsEnumerable();
        if (charts) all = all.Concat([new(HomeKind.SongChart, "local"), new(HomeKind.ArtistChart, "local")]);
        if (userId is not null) all = all.Concat(playlists.Select(p => Pin(userId, p.Id, p.Title, p.Art)));
        return all.Where(s => seen.Add(s.Id)).ToList();
    }

    /// <summary>A signed-in account's own blocks join the page once (its own first, the local ones last).</summary>
    public static List<HomeSection> Adopt(IReadOnlyList<HomeSection> sections, string? userId)
    {
        var have = sections.Select(s => s.Id).ToHashSet();
        var fresh = Defaults(userId).Where(s => !have.Contains(s.Id)).ToList();
        return [.. fresh.Where(s => s.Account != "local"), .. sections, .. fresh.Where(s => s.Account == "local")];
    }

    public static List<HomeSection> Move(IReadOnlyList<HomeSection> sections, string from, string onto)
    {
        var list = sections.ToList();
        int i = list.FindIndex(s => s.Id == from), j = list.FindIndex(s => s.Id == onto);
        if (i < 0 || j < 0 || i == j) return list;
        var s = list[i];
        list.RemoveAt(i);
        list.Insert(j, s);
        return list;
    }

    public static string Save(IEnumerable<HomeSection> sections) => JsonSerializer.Serialize(sections, Json);

    public static List<HomeSection>? Load(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try { return JsonSerializer.Deserialize<List<HomeSection>>(json, Json); }
        catch (JsonException) { return null; }
    }
}

/// <summary>Packing like iOS's Control Center (BlockPacking in Home.swift): each block takes the highest free place
/// (leftmost on a tie) for its width, in the page's order.</summary>
public static class BlockPacking
{
    /// <summary>Every block is at most four rows tall; a single column stays at most two tall.</summary>
    public const int Tallest = 4;

    public readonly record struct Item(int W, double Height, int? Column = null);

    public static List<(int W, int H)> Spans(int cols)
    {
        var output = new List<(int, int)>();
        for (var h = 1; h <= Tallest; h++)
            for (var w = 1; w <= Math.Max(1, cols); w++)
                if (!(w == 1 && h > 2)) output.Add((w, h));
        return output;
    }

    public static (List<(int Col, double Top)> Spots, double Height) Place(IReadOnlyList<Item> items, int cols, double gap)
    {
        var sky = new double[Math.Max(1, cols)];
        var output = new List<(int, double)>();
        foreach (var item in items)
        {
            var w = Math.Min(sky.Length, Math.Max(1, item.W));
            var best = (Col: 0, Top: double.PositiveInfinity);
            int? pinned = item.Column is { } c0 ? Math.Min(sky.Length - w, Math.Max(0, c0)) : null;
            for (var x = pinned ?? 0; x <= (pinned ?? sky.Length - w); x++)
            {
                var top = sky.Skip(x).Take(w).Max();
                if (top < best.Top - 0.5) best = (x, top);
            }
            for (var c = best.Col; c < best.Col + w; c++) sky[c] = best.Top + item.Height + gap;
            output.Add(best);
        }
        return (output, Math.Max(0, sky.Max() - gap));
    }

    /// <summary>The size a pulled corner has reached: it commits 30 % into the next cell and goes back as easily.</summary>
    public static int Next(int current, double pulled)
    {
        var n = current;
        while (pulled > n + 0.3) n++;
        while (n > 1 && pulled < n - 1 + 0.25) n--;
        return n;
    }

    public static (int W, int H) Nearest(int w, int h, int cols, (int W, int H) current)
    {
        int Cost((int W, int H) s)
        {
            var sw = Math.Min(cols, s.W);
            return Math.Abs(sw - w) * 10 + Math.Abs(s.H - h) * 10 + (sw == current.W && s.H == current.H ? 1 : 0);
        }
        var best = Spans(cols).OrderBy(Cost).FirstOrDefault(current);
        return (Math.Min(cols, best.W), best.H);
    }
}
