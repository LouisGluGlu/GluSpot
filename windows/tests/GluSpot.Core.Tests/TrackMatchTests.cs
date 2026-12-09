using GluSpot.Core.Library;
using Xunit;

namespace GluSpot.Core.Tests;

public class TrackMatchTests
{
    [Fact]
    public void SameSongIsExact() =>
        Assert.True(TrackMatch.Score("晴天", "周杰伦", 269_000, "晴天", "周杰伦", 269_500) >= TrackMatch.Exact);

    [Fact]
    public void FeaturingAndBracketsDoNotHurt() =>
        Assert.True(TrackMatch.Score("Stay (feat. Justin Bieber)", "The Kid LAROI", 141_000, "Stay", "The Kid LAROI / Justin Bieber", 141_000) >= TrackMatch.Exact);

    [Fact]
    public void LiveVersionIsMarkedDown()
    {
        var studio = TrackMatch.Score("后来", "刘若英", 341_000, "后来", "刘若英", 341_000);
        var live = TrackMatch.Score("后来", "刘若英", 341_000, "后来 (Live)", "刘若英", 341_000);
        Assert.True(live < studio);
        Assert.True(live < TrackMatch.Exact);
    }

    [Fact]
    public void OtherArtistIsNoMatch() => Assert.Equal(0, TrackMatch.Score("晴天", "周杰伦", 0, "晴天", "孙燕姿", 0));

    [Fact]
    public void FarLengthIsNoMatch() => Assert.Equal(0, TrackMatch.Score("Hello", "Adele", 295_000, "Hello", "Adele", 120_000));

    [Fact]
    public void UnknownArtistStillLikely() => Assert.True(TrackMatch.Score("夜曲", "", 0, "夜曲", "周杰伦", 226_000) >= TrackMatch.Likely);

    [Fact]
    public void CoreDropsTails() => Assert.Equal("Shape of You", TrackMatch.Core("Shape of You - Remastered"));
}
