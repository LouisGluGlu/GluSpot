using GluSpot.Core.Library;
using Xunit;

namespace GluSpot.Core.Tests;

/// <summary>The home page's blocks (apple/GluSpot/Library/Home.swift).</summary>
public class HomeTests
{
    [Fact]
    public void BlocksTakeTheHighestFreePlace()
    {
        var (spots, height) = BlockPacking.Place([new(2, 100), new(2, 50), new(2, 50), new(4, 30)], 4, 10);
        Assert.Equal([(0, 0d), (2, 0d), (2, 60d), (0, 120d)], spots);
        Assert.Equal(150, height);
    }

    [Fact]
    public void APinnedColumnIsKept()
    {
        var (spots, _) = BlockPacking.Place([new(1, 10), new(2, 10, Column: 3)], 4, 0);
        Assert.Equal((2, 0d), spots[1]);
    }

    [Fact]
    public void ACornerCommitsThirtyPercentIn()
    {
        Assert.Equal(2, BlockPacking.Next(2, 2.29));
        Assert.Equal(3, BlockPacking.Next(2, 2.31));
        Assert.Equal(1, BlockPacking.Next(2, 1.2));
        // One column is at most two tall: the nearest allowed size is two wide.
        Assert.Equal((2, 4), BlockPacking.Nearest(1, 4, 4, (2, 2)));
    }

    [Fact]
    public void SectionsRoundTripAndAdopt()
    {
        var s = HomeSections.Adopt([new(HomeKind.Recent, "local"), HomeSections.Pin("1", "9", "My", "a")], "1");
        Assert.Equal(["daily:netease:1:", "fm:netease:1:", "recommended:netease:1:", "recent:local:", "playlist:netease:1:9", "again:local:"], s.Select(x => x.Id));
        var back = HomeSections.Load(HomeSections.Save(s))!;
        Assert.Equal(s, back);
        Assert.Contains("\"qqRoam\"", HomeSections.Save([new(HomeKind.QqRoam, "qq:2")]));
        Assert.Equal(["recent:local:", "again:local:"], HomeSections.Live(s, null).Select(x => x.Id));
        var add = HomeSections.Addable(s, "1", [("9", "My", "a"), ("8", "Other", "")], charts: false);
        Assert.Equal(["playlist:netease:1:8"], add.Select(x => x.Id));
        Assert.Equal("fm:netease:1:", HomeSections.Move(s, "fm:netease:1:", "daily:netease:1:")[0].Id);
    }
}
