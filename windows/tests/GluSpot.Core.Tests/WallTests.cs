using GluSpot.Core.Library;
using GluSpot.Core.Net;

namespace GluSpot.Core.Tests;

/// <summary>Ported from apple/GluSpotTests/CoreTests.swift (Android MosaicTest and Round653Test).</summary>
public class WallTests
{
    [Fact]
    public void MosaicCoversEveryCellOnce()
    {
        var counts = Enumerable.Range(0, 23).Select(i => 30 - i).ToList();
        const int cols = 6;
        var tiles = Mosaic.Layout(counts, cols, 7);
        var rows = tiles.Max(t => t.Row + t.Span);
        var seen = new HashSet<(int, int)>();
        foreach (var t in tiles)
            for (var x = t.Col; x < t.Col + t.Span; x++)
                for (var y = t.Row; y < t.Row + t.Span; y++) Assert.True(seen.Add((x, y)));
        Assert.Equal(cols * rows, seen.Count);
        Assert.Equal(Enumerable.Range(0, counts.Count).ToHashSet(), tiles.Select(t => t.Index).ToHashSet());
        Assert.Equal(3, tiles.First(t => t.Index == 0).Span);
    }

    [Fact]
    public void PlaneIsGapless()
    {
        var plane = new WallPlane(Enumerable.Range(0, 37).Select(i => 40 - i).ToList(), 6, 5);
        foreach (var (c, r) in new[] { (0, 0), (-50, -300), (70, 400), (-33, 250), (90, -120) })
        {
            var hits = new Dictionary<(int, int), int>();
            foreach (var t in plane.Visible(c, r, c + 9, r + 12))
                for (var x = t.Col; x < t.Col + t.Span; x++)
                    for (var y = t.Row; y < t.Row + t.Span; y++) hits[(x, y)] = hits.GetValueOrDefault((x, y)) + 1;
            for (var x = c; x <= c + 9; x++) for (var y = r; y <= r + 12; y++) Assert.Equal(1, hits.GetValueOrDefault((x, y)));
        }
    }

    [Fact]
    public void GrownBlockLeavesWholeCells()
    {
        var plane = new WallPlane(Enumerable.Range(0, 40).Select(i => 41 - i).ToList(), 7, 9);
        foreach (var t in plane.Visible(-10, -10, 12, 14).Take(60))
            for (var n = 3; n <= 5; n++)
            {
                var a = WallPlane.Area(t, n);
                Assert.True(t.Col >= a.Col && t.Row >= a.Row && t.Col + t.Span <= a.Col + a.Cells && t.Row + t.Span <= a.Row + a.Cells);
                var touched = plane.Visible(a.Col, a.Row, a.Col + a.Cells - 1, a.Row + a.Cells - 1);
                var fills = WallPlane.Fills(a, touched, 40);
                Assert.DoesNotContain(fills, f => a.Has(f.Col, f.Row));
                var want = touched.Where(q => q.Span > 1)
                    .SelectMany(q => Enumerable.Range(0, q.Span).SelectMany(x => Enumerable.Range(0, q.Span).Select(y => (q.Col + x, q.Row + y))))
                    .Where(p => !a.Has(p.Item1, p.Item2)).ToHashSet();
                Assert.Equal(want, fills.Select(f => (f.Col, f.Row)).ToHashSet());
            }
    }

    [Fact]
    public void AlbumsGatherTheirSongs()
    {
        static WallEntry E(string id, string album, string artist, int n, string art = "") =>
            new(new Song(id, "t" + id, artist, album, art, 1000), n);
        var l = WallAlbum.Gather([E("1", "叶惠美", "周杰伦", 2), E("2", "叶惠美 (Deluxe)", "A/周杰伦", 5), E("3", "", "x", 1), E("4", "", "x", 1),
            E("5", "叶惠美", "别人", 1), E("6", "合辑", "甲", 1, "https://p1.music.126.net/a/b.jpg?param=1y1"), E("7", "合辑", "乙", 1, "http://p2.music.126.net/a/b.jpg")]);
        Assert.Equal(5, l.Count);
        Assert.Equal(["2", "1"], l[0].Songs.Select(s => s.Song.Id));
        Assert.Equal(["6", "7"], l.First(a => a.Songs.Any(s => s.Song.Id == "6")).Songs.Select(s => s.Song.Id).Order());
    }
}
