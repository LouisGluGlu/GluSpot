using GluSpot.Core.Library;
using GluSpot.Core.Net;

namespace GluSpot.Core.Tests;

public class MvMatchTests
{
    private static Mv Clip(string name, int ms = 240_000) => new("1", name, "", ms);

    [Theory]
    [InlineData("晴天", true)]
    [InlineData("晴天 (Live)", false)]
    [InlineData("2023 演唱会 现场", false)]
    [InlineData("Teaser", false)]
    public void Own_leaves_out_shows_and_trailers(string name, bool own) => Assert.Equal(own, MvMatch.Own(Clip(name)));

    [Fact]
    public void Of_finds_the_song_by_its_core_title()
    {
        var mvs = new[] { Clip("七里香 (Live)"), Clip("七里香"), Clip("晴天") };
        Assert.Equal("七里香", MvMatch.Of("七里香", mvs)?.Name);
        Assert.Null(MvMatch.Of("稻香", mvs));
    }

    [Fact]
    public void Start_is_the_chorus_moved_by_a_longer_video_else_the_middle()
    {
        Assert.Equal(60_000, MvMatch.Start(Clip("a", 200_000), 200_000, 60_000));
        Assert.Equal(80_000, MvMatch.Start(Clip("a", 220_000), 200_000, 60_000));
        Assert.Equal(97_500, MvMatch.Start(Clip("a", 200_000), 200_000, null));
        Assert.Equal(97_500, MvMatch.Start(Clip("a", 200_000), 200_000, 199_000));
    }
}
