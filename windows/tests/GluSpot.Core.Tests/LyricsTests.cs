using GluSpot.Core.Colors;
using GluSpot.Core.Lyrics;
using Xunit;

namespace GluSpot.Core.Tests;

/// <summary>Ported from apple/GluSpotTests/CoreTests.swift (itself from Android's LyricsTest), same values.</summary>
public class LyricsTests
{
    private static IReadOnlyList<LyricLine> Lines(string yrc = "", string lrc = "", string translation = "") =>
        LyricSheet.Parse(new LyricSource(yrc, lrc, translation)).Lines;

    [Fact]
    public void YrcWordsKeepTheirOwnTiming()
    {
        var l = LyricSheet.Parse(new LyricSource("{\"t\":0,\"c\":[{\"tx\":\"作词: \"}]}\n[1000,2000](1000,500,0)你(1500,700,0)好(2200,800,0)啊\n[3500,1000](3500,1000,0)Hello world"));
        Assert.Equal(["你好啊", "Hello world"], l.Lines.Select(x => x.Text));
        Assert.Equal(1500, l.Lines[0].Words[1].StartMs);
        Assert.Equal(3000, l.Lines[0].EndMs);
        Assert.Equal([0, -1, 1], new[] { l.IndexAt(2000), l.IndexAt(500), l.IndexAt(9000) });
    }

    [Fact]
    public void MalformedYrcFallsBackToLrc()
    {
        var l = Lines(yrc: "garbage", lrc: "[00:01.00]first\n[00:03.50][00:10.000]repeat\n[00:05.5]third",
            translation: "[00:01.10]第一\n[00:05.50]第三");
        Assert.Equal([1000, 3500, 5500, 10000], l.Select(x => x.StartMs));
        Assert.Equal(["第一", "", "第三"], l.Take(3).Select(x => x.Translation));
    }

    [Fact]
    public void CreditsAreDropped() =>
        Assert.Equal(["real line"], Lines(lrc: "[00:00.00]作词：A\n[00:00.50]作曲 : B\n[00:12.00]real line").Select(x => x.Text));

    [Fact]
    public void BackingVocal()
    {
        var l = Lines(yrc: "[1000,3000](1000,300,0)You (1300,300,0)wanna (1600,300,0)get (1900,500,0)high (2600,800,0)(High)");
        Assert.Equal("You wanna get high", l[0].Text);
        Assert.Equal("High", l[0].Aside);
        Assert.Equal([2600], l[0].AsideWords.Select(w => w.StartMs));
        Assert.Equal(4, l[0].Words.Count);
    }

    [Fact]
    public void UntimedAside()
    {
        var l = Lines(lrc: "[00:01.00]我在这里（我在这里）\n[00:05.00]keep () going");
        Assert.Equal(["我在这里", "keep () going"], l.Select(x => x.Text));
        Assert.Equal(["我在这里", ""], l.Select(x => x.Aside));
    }

    [Fact]
    public void StandaloneBracketJoins()
    {
        var l = Lines(yrc: "[1000,2000](1000,1000,0)And I ain't (2000,1000,0)your girlfriend\n[3100,900](3100,900,0)(Girlfriend)\n[4200,2000](4200,2000,0)But you");
        Assert.Equal(2, l.Count);
        Assert.Equal("Girlfriend", l[0].Aside);
        Assert.Equal([3100, 4000], new[] { l[0].AsideStartMs, l[0].AsideEndMs });
    }

    [Fact]
    public void StraddledBracket()
    {
        var l = Lines(yrc: "[0,2000](0,1000,0)stay with (1000,1000,0)me(oh)");
        Assert.Equal("stay with me", l[0].Text);
        Assert.Equal(1500, l[0].AsideWords[0].StartMs);
    }

    [Fact]
    public void ReadingConstants()
    {
        Assert.Equal([1, 0.25, 0.175, 0.10, 0.10], new[] { 0, 1, 2, 3, 9 }.Select(d => Reading.Alpha(d == 0, d)));
        Assert.Equal(["hi", "你", "好"], Reading.Pieces("hi 你好").Select(p => p.Text));
    }

    [Fact]
    public void AsideUnits()
    {
        var inline = new LyricLine(0, 1000, "a", []) { Aside = "hold me tight" };
        var u = Reading.AsideUnits(inline, (100, 1100));
        Assert.Equal(["hold", "me", "tight"], u.Select(x => x.Text));
        Assert.Equal([100, 1100], new[] { u[0].StartMs, u[2].StartMs + u[2].DurationMs });
        var timed = inline with { AsideStartMs = 500, AsideEndMs = 900, AsideWords = [new LyricWord("hold ", 500, 400)] };
        Assert.Equal([500], Reading.AsideUnits(timed, (500, 900)).Select(x => x.StartMs));
        Assert.True(Reading.AsideLive(timed, null, 900 + Reading.DissolveMs));
        Assert.False(Reading.AsideLive(timed, null, 900 + Reading.DissolveMs + 500));
    }

    [Fact]
    public void GapsMarkIntroAndInterlude()
    {
        var l = Lines(yrc: "[6000,1000](6000,1000,0)one\n[7000,1000](7000,1000,0)two\n[15000,1000](15000,1000,0)three");
        var rows = Reading.Rows(l);
        Assert.IsType<LyricRow.Gap>(rows[0]);
        Assert.Equal(5, rows.Count);
        Assert.Equal(8000, ((LyricRow.Gap)rows[3]).Value.StartMs);
    }

    /// <summary>Android's Palette leaves out near-black, near-white and skin-like colours before counting.</summary>
    [Fact]
    public void PaletteFilter()
    {
        var px = new List<byte>();
        foreach (var (rgb, n) in new (byte[], int)[] { ([0, 0, 0], 40), ([255, 255, 255], 30), ([200, 152, 112], 20), ([16, 64, 200], 10) })
            for (var i = 0; i < n; i++) px.AddRange([.. rgb, 255]);
        var pool = CoverPalette.Swatches(px.ToArray());
        Assert.Equal([new Swatch(new Rgb(16 / 255.0, 64 / 255.0, 200 / 255.0), 1)], pool);
    }

    [Fact]
    public void PaletteQuantizes()
    {
        var px = new List<byte>();
        for (var i = 0; i < 32; i++) for (var j = 0; j < 32; j++) px.AddRange([64, (byte)(i * 8), (byte)(j * 8), 255]);
        var pool = CoverPalette.Swatches(px.ToArray());
        Assert.InRange(pool.Count, 9, 16);
        Assert.Equal(1, pool.Sum(s => s.Share), 9);
    }

    [Fact]
    public void SolidSurfaceKeepsWordsReadable()
    {
        foreach (var dark in new[] { true, false })
            for (var hue = 0.0; hue < 360; hue += 30)
            {
                var c = Tint.SolidSurface(Rgb.Hsv(hue, 0.8, 0.7), dark, Tint.DefaultSolidMix);
                Assert.True(Rgb.Contrast(c, dark ? Rgb.White : Rgb.Black) >= 4.5);
            }
        Assert.NotNull(Tint.Album([new Swatch(Rgb.Hsv(200, 0.8, 0.7), 1)]));
    }
}
