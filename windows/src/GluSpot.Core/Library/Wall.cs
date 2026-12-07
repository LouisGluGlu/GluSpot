using System.Text;
using System.Text.RegularExpressions;
using GluSpot.Core.Net;

namespace GluSpot.Core.Library;

/// <summary>One cover of the album mosaic: album <c>Index</c> at a grid cell, <c>Span</c> cells wide and high.</summary>
public readonly record struct MosaicTile(int Index, int Col, int Row, int Span);

/// <summary>SplitMix64, as the Apple app's SeededRandom.</summary>
internal struct SeededRandom(long seed)
{
    private ulong _state = unchecked((ulong)seed);

    public ulong Next()
    {
        unchecked
        {
            _state += 0x9E3779B97F4A7C15;
            var z = _state;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
            return z ^ (z >> 31);
        }
    }

    public int Below(int n) => (int)(Next() % (ulong)n);
}

/// <summary>Ports of <c>apple/GluSpot/Library/Wall.swift</c>: the mosaic, the endless plane and the albums.</summary>
public static class Mosaic
{
    /// <summary>Covers sized by plays (most first in <paramref name="counts"/>), each in the first place it fits;
    /// holes are filled by going through the albums again, so it is one gapless picture.</summary>
    public static List<MosaicTile> Layout(IReadOnlyList<int> counts, int cols, long seed)
    {
        if (counts.Count == 0 || cols <= 0) return [];
        var top = (float)Math.Max(1, counts.Max());
        var spans = counts.Select((c, i) =>
        {
            var share = c / top;
            return cols >= 6 && i < 2 && share >= 0.5 ? 3 : cols >= 4 && i < cols * 2 && share >= 0.25 ? 2 : 1;
        }).ToArray();
        var random = new SeededRandom(seed);
        var order = Enumerable.Range(0, counts.Count).ToArray();
        for (var i = order.Length - 1; i > 0; i--)
        {
            var j = random.Below(i + 1);
            (order[i], order[j]) = (order[j], order[i]);
        }
        var grid = new List<bool[]>();
        var tiles = new List<MosaicTile>();
        var from = 0;
        foreach (var i in order)
        {
            var span = Math.Min(spans[i], cols);
            // Rows full to the brim are never looked at again.
            while (from < grid.Count && !grid[from].Contains(false)) from++;
            for (var r = from; ; r++)
            {
                var placedAt = -1;
                for (var c = 0; c <= cols - span && placedAt < 0; c++)
                {
                    var free = true;
                    for (var y = r; y < r + span && free; y++)
                        for (var x = c; x < c + span; x++)
                            if (y < grid.Count && grid[y][x]) { free = false; break; }
                    if (free) placedAt = c;
                }
                if (placedAt < 0) continue;
                while (grid.Count < r + span) grid.Add(new bool[cols]);
                for (var y = r; y < r + span; y++) for (var x = placedAt; x < placedAt + span; x++) grid[y][x] = true;
                tiles.Add(new MosaicTile(i, placedAt, r, span));
                break;
            }
        }
        var k = 0;
        for (var r = 0; r < grid.Count; r++)
            for (var c = 0; c < cols; c++)
                if (!grid[r][c]) tiles.Add(new MosaicTile(order[k++ % order.Length], c, r, 1));
        return tiles;
    }
}

/// <summary>A cover placed on the endless wall, in cells.</summary>
public readonly record struct WallTile(int Strip, int Block, int N, int Album, int Col, int Row, int Span)
{
    public (int, int, int) Key => (Strip, Block, N);
}

/// <summary>A place on the wall grown to <c>Cells</c> × <c>Cells</c> about its own middle.</summary>
public readonly record struct WallArea(int Col, int Row, int Cells)
{
    public bool Has(int x, int y) => x >= Col && x < Col + Cells && y >= Row && y < Row + Cells;
}

public readonly record struct WallFill(int Col, int Row, int Album);

/// <summary>The endless plane: vertical strips side by side without end, each a column of whole mosaics, every
/// one shuffled differently and made as it is first seen (Android WallPlane).</summary>
public sealed class WallPlane(IReadOnlyList<int> counts, int cols, long seed)
{
    private readonly Dictionary<(int Strip, int I), (List<MosaicTile> Tiles, int Rows)> _blocks = [];
    public int Cols { get; } = cols;

    private (List<MosaicTile> Tiles, int Rows) Block(int strip, int i)
    {
        if (_blocks.TryGetValue((strip, i), out var b)) return b;
        var t = Mosaic.Layout(counts, Cols, unchecked(seed + i * 7919L + strip * 104_729L));
        b = (t, t.Count == 0 ? 1 : t.Max(x => x.Row + x.Span));
        _blocks[(strip, i)] = b;
        return b;
    }

    /// <summary>The covers touching columns c0…c1 and rows r0…r1.</summary>
    public List<WallTile> Visible(int c0, int r0, int c1, int r1)
    {
        var output = new List<WallTile>();
        if (counts.Count == 0) return output;
        int FloorDiv(int a) => (int)Math.Floor((double)a / Cols);
        for (var s = FloorDiv(c0); s <= FloorDiv(c1); s++)
        {
            int i = 0, top = 0;
            while (top > r0) { i--; top -= Block(s, i).Rows; }
            while (top <= r1)
            {
                var b = Block(s, i);
                if (top + b.Rows > r0)
                {
                    for (var n = 0; n < b.Tiles.Count; n++)
                    {
                        var t = b.Tiles[n];
                        int c = s * Cols + t.Col, r = top + t.Row;
                        if (c <= c1 && c + t.Span > c0 && r <= r1 && r + t.Span > r0) output.Add(new WallTile(s, i, n, t.Index, c, r, t.Span));
                    }
                }
                top += b.Rows;
                i++;
            }
        }
        return output;
    }

    public static WallArea Area(WallTile t, int cells)
    {
        var n = Math.Max(cells, t.Span);
        return new WallArea(t.Col - (n - t.Span) / 2, t.Row - (n - t.Span) / 2, n);
    }

    /// <summary>What is left of neighbours partly under the grown place, laid again in whole one-cell covers.</summary>
    public static List<WallFill> Fills(WallArea a, IEnumerable<WallTile> tiles, int albums)
    {
        var output = new List<WallFill>();
        foreach (var t in tiles)
        {
            if (t.Span <= 1) continue;
            var cells = new List<(int X, int Y)>();
            for (var y = 0; y < t.Span; y++) for (var x = 0; x < t.Span; x++) cells.Add((t.Col + x, t.Row + y));
            var left = cells.Where(c => !a.Has(c.X, c.Y)).ToList();
            if (left.Count == 0 || left.Count == cells.Count) continue;
            for (var k = 0; k < left.Count; k++) output.Add(new WallFill(left[k].X, left[k].Y, k == 0 ? t.Album : (t.Album + 7 * k + 3) % albums));
        }
        return output;
    }
}

/// <summary>A song and how often it was played, for the wall's sizes.</summary>
public sealed record WallEntry(Song Song, int Count);

/// <summary>One album on the wall: its songs, most played first.</summary>
public sealed record WallAlbum(IReadOnlyList<WallEntry> Songs)
{
    public int Count => Songs.Sum(s => s.Count);
    public Song Top => Songs[0].Song;
    public string Art => Songs.FirstOrDefault(s => s.Song.ArtworkUrl.Length > 0)?.Song.ArtworkUrl ?? "";

    private static readonly Regex Edition = new(@"(?i)\s*-\s*(single|ep)$", RegexOptions.Compiled);
    private static readonly Regex Brackets = new(@"[(\[（【「『].*?[)\]）】」』]", RegexOptions.Compiled);

    private static string Norm(string s)
    {
        var b = new StringBuilder();
        foreach (var c in s.Normalize(NormalizationForm.FormKC).ToLowerInvariant()) if (char.IsLetterOrDigit(c)) b.Append(c);
        return b.ToString();
    }

    private static string AlbumKey(string a) => Norm(Edition.Replace(Brackets.Replace(a, " ").Trim(), ""));

    /// <summary>The picture itself, whatever size or host it is asked from.</summary>
    private static string ArtKey(string url)
    {
        var bare = url.Split('?')[0];
        var path = bare.Contains("://", StringComparison.Ordinal) ? bare[(bare.IndexOf("://", StringComparison.Ordinal) + 3)..] : bare;
        var slash = path.IndexOf('/');
        return slash >= 0 ? path[(slash + 1)..] : path;
    }

    /// <summary>Two songs share an album when their pictures are the same, or its name is and they have an artist
    /// in common. Chained: a song linking two groups joins them.</summary>
    public static List<WallAlbum> Gather(IReadOnlyList<WallEntry> entries)
    {
        var parent = Enumerable.Range(0, entries.Count).ToArray();
        var seen = new Dictionary<string, int>();
        int Root(int i)
        {
            while (parent[i] != i) { parent[i] = parent[parent[i]]; i = parent[i]; }
            return i;
        }
        for (var i = 0; i < entries.Count; i++)
        {
            var e = entries[i];
            var keys = new List<string>();
            var art = ArtKey(e.Song.ArtworkUrl);
            var album = AlbumKey(e.Song.Album);
            if (art.Length > 0) keys.Add("art:" + art);
            if (album.Length > 0)
                keys.AddRange(e.Song.Artist.Split(['/', ',', '、', '&']).Select(Norm).Where(x => x.Length > 0).Select(x => $"album:{album}|{x}"));
            foreach (var k in keys)
            {
                if (seen.TryGetValue(k, out var first)) parent[Root(i)] = Root(first);
                else seen[k] = i;
            }
        }
        var groups = new Dictionary<int, List<WallEntry>>();
        var order = new List<int>();
        for (var i = 0; i < entries.Count; i++)
        {
            var r = Root(i);
            if (!groups.TryGetValue(r, out var g)) { order.Add(r); groups[r] = g = []; }
            g.Add(entries[i]);
        }
        // Stable, most first.
        return order.Select(r => new WallAlbum(groups[r].Select((e, k) => (e, k)).OrderByDescending(x => x.e.Count).ThenBy(x => x.k).Select(x => x.e).ToList()))
            .Select((a, k) => (a, k)).OrderByDescending(x => x.a.Count).ThenBy(x => x.k).Select(x => x.a).ToList();
    }
}
