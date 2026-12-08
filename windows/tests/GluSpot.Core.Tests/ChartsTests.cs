using GluSpot.Core.Library;
using GluSpot.Core.Net;

namespace GluSpot.Core.Tests;

public class ChartsTests
{
    private static Song S(string id, string title, string artist) => new(id, title, artist, "", "", 200_000);

    [Fact]
    public void Songs_on_several_charts_add_up_and_netease_copy_plays()
    {
        var ne = new List<Song> { S("1", "晴天", "周杰伦"), S("2", "稻香", "周杰伦") };
        var qq = new List<Song> { S("qq:a", "稻香 (Live)", "周杰伦 / 某人"), S("qq:b", "七里香", "周杰伦") };
        var merged = Charts.Merge([("netease", ne), ("qq", qq)]);
        Assert.Equal("2", merged[0].Song.Id);
        Assert.Equal(2, merged[0].Ranks.Count);
        Assert.Equal(new[] { "2", "1", "qq:b" }, merged.Select(m => m.Song.Id));
    }

    [Fact]
    public void Artists_merge_by_name_and_keep_the_netease_trend()
    {
        var ne = new List<ChartArtist> { new("10", "周杰伦", "", 1, 3), new("11", "林俊杰", "", 2, 0) };
        var kg = new List<ChartArtist> { new("", "林俊杰", "a.jpg", 1, 0) };
        var merged = Charts.Merge([("netease", ne), ("kugou", kg)]);
        Assert.Equal("林俊杰", merged[0].Name);
        Assert.Equal("a.jpg", merged[0].Avatar);
        Assert.Equal(2, merged[1].Trend);
    }

    [Fact]
    public void Scores_a_netease_match()
    {
        Assert.Equal(4, Charts.Score(S("1", "晴天", "周杰伦"), "晴天", "周杰伦", 201_000));
        Assert.True(Charts.Score(S("1", "晴天 (Live)", "别人"), "晴天", "周杰伦", 0) < 2 + 1);
    }
}
