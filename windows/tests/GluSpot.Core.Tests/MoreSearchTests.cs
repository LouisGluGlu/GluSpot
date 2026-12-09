using GluSpot.Core.Net;

namespace GluSpot.Core.Tests;

public class MoreSearchTests
{
    private static Song S(string id, string title, string artist) => new(id, title, artist, "", "", 240_000);

    private static readonly HashSet<string> Nobody = [];

    [Fact]
    public void A_song_first_on_several_platforms_leads_a_cover_first_on_one()
    {
        // 一路向北 as searched: NetEase has only covers; QQ, Apple Music and 酷狗 have 周杰伦's first.
        var rows = MoreSearch.Merge(new (string, IReadOnlyList<Song>)[]
        {
            ("netease", [S("1", "一路向北", "李风风"), S("2", "一路向北 (钢琴版)", "纪钧瀚"), S("3", "一路向北", "冷漠")]),
            ("qq", [S("qq:a::1", "一路向北", "周杰伦"), S("qq:b::2", "一路向北", "冷漠")]),
            ("apple", [S("am:1", "一路向北", "周杰伦"), S("am:2", "一路向北", "冷漠")]),
            ("kugou", [S("kg:1", "一路向北", "周杰伦")]),
        }, Nobody);
        Assert.Equal("周杰伦", rows[0].Song.Artist);
        Assert.Equal(["qq", "apple", "kugou"], rows[0].Platforms);
        Assert.Equal("冷漠", rows[1].Song.Artist);
        Assert.Equal("李风风", rows[2].Song.Artist);
    }

    [Fact]
    public void Equal_scores_keep_the_order_taken_in_turns()
    {
        var rows = MoreSearch.Merge(new (string, IReadOnlyList<Song>)[]
        {
            ("netease", [S("1", "A", "x"), S("2", "B", "y")]),
            ("qq", [S("qq:c::3", "C", "z"), S("qq:d::4", "D", "w")]),
        }, Nobody);
        Assert.Equal(["A", "C", "B", "D"], rows.Select(r => r.Song.Title));
    }

    [Fact]
    public void A_version_the_query_does_not_name_is_its_own_row_and_ranks_lower()
    {
        // 小幸运: a 催泪版 on every platform against 田馥甄's original on three.
        var rows = MoreSearch.Merge(new (string, IReadOnlyList<Song>)[]
        {
            ("netease", [S("1", "小幸运 (催泪版)", "cici_"), S("2", "小幸运", "胡夏")]),
            ("qq", [S("qq:a::1", "小幸运", "田馥甄"), S("qq:b::2", "小幸运 (催泪版)", "cici_")]),
            ("apple", [S("am:1", "小幸运 (催泪版)", "cici_"), S("am:2", "小幸运", "田馥甄")]),
            ("kugou", [S("kg:1", "小幸运", "田馥甄"), S("kg:2", "小幸运 (催泪版)", "cici_")]),
        }, Nobody, "小幸运");
        Assert.Equal("田馥甄", rows[0].Song.Artist);
        // Asked for by name, the version leads.
        var asked = MoreSearch.Merge(new (string, IReadOnlyList<Song>)[]
        {
            ("netease", [S("1", "小幸运 (催泪版)", "cici_")]),
            ("qq", [S("qq:a::1", "小幸运", "田馥甄")]),
        }, Nobody, "小幸运 催泪版");
        Assert.Equal("cici_", asked[0].Song.Artist);
    }

    [Fact]
    public void An_upload_signed_like_the_singer_does_not_play_for_the_original()
    {
        // 稻香: NetEase has only "稻香(治愈版) / 周杰伦." and "稻香 / 周杰伦.", the others 周杰伦's own.
        var rows = MoreSearch.Merge(new (string, IReadOnlyList<Song>)[]
        {
            ("netease", [S("1", "稻香(治愈版)", "周杰伦. / 街道办GDC"), S("2", "稻香", "周杰伦.")]),
            ("qq", [S("qq:a::1", "稻香", "周杰伦")]),
            ("apple", [S("am:1", "稻香", "周杰倫")]),
            ("kugou", [S("kg:1", "稻香", "周杰伦")]),
        }, new HashSet<string> { "netease" }, "稻香");
        Assert.Equal("稻香", rows[0].Song.Title);
        Assert.NotEqual("1", rows[0].Song.Id);
        Assert.NotEqual("2", rows[0].Song.Id);
        Assert.DoesNotContain(rows, r => r.Song.Id == "1" && r.Platforms.Length > 1);
    }

    [Theory]
    [InlineData("田馥甄", "田馥甄", true)]
    [InlineData("邓紫棋", "G.E.M.邓紫棋", true)]
    [InlineData("周杰伦", "林俊杰 / 周杰伦", true)]
    [InlineData("田馥甄", "田馥甄的小迷妹", false)]
    [InlineData("周杰伦", "李风风", false)]
    public void Same_singer_for_playing_as_another_platform_s_copy(string a, string b, bool same) =>
        Assert.Equal(same, GluSpot.Core.Library.TrackMatch.SameSinger(a, b));

    [Theory]
    [InlineData("稻香", "稻香", true)]
    [InlineData("稻香", "稻香(治愈版)", false)]
    [InlineData("晴天", "晴天 (Live)", false)]
    [InlineData("一路向北", "一路向北 (钢琴版)", false)]
    [InlineData("Love Story (Taylor's Version)", "Love Story (Taylor’s Version)", true)]
    public void Same_version_for_playing_as_another_platform_s_copy(string a, string b, bool same) =>
        Assert.Equal(same, GluSpot.Core.Library.TrackMatch.SameVersion(a, b));

    [Fact]
    public void The_copy_that_plays_comes_from_a_signed_in_platform()
    {
        var rows = MoreSearch.Merge(new (string, IReadOnlyList<Song>)[]
        {
            ("netease", [S("1", "晴天", "周杰伦")]),
            ("qq", [S("qq:a::1", "晴天", "周杰伦")]),
        }, new HashSet<string> { "qq" });
        Assert.Equal("qq:a::1", rows.Single().Song.Id);
    }
}
