using GluSpot.Core.Library;
using Xunit;

namespace GluSpot.Core.Tests;

public class PlaylistImportTests
{
    [Fact]
    public void Links_in_a_share_sentence()
    {
        var l = PlaylistImport.Links("分享歌单《夜》: https://music.163.com/playlist?id=123&uid=9 (@网易云音乐)，还有 https://y.qq.com/n/ryqq/playlist/456。 https://example.com/x");
        Assert.Equal(["https://music.163.com/playlist?id=123&uid=9", "https://y.qq.com/n/ryqq/playlist/456"], l);
        Assert.Equal("QQ 音乐", PlaylistImport.Platform(l[1]));
        Assert.Equal("456", PlaylistImport.Id(l[1], @"playlist/(\d+)"));
        Assert.True(PlaylistImport.IsShort("https://163cn.tv/abc"));
        Assert.False(PlaylistImport.IsShort(l[0]));
    }

    [Fact]
    public void Text_lines_drop_numbers_and_split_on_dashes()
    {
        var l = PlaylistImport.Text("1. 晴天 - 周杰伦\n\n后来\n02、 Yellow — Coldplay");
        Assert.Equal(3, l.Songs.Count);
        Assert.Equal(("晴天", "周杰伦"), (l.Songs[0].Title, l.Songs[0].Artist));
        Assert.Equal(("后来", ""), (l.Songs[1].Title, l.Songs[1].Artist));
        Assert.Equal(("Yellow", "Coldplay"), (l.Songs[2].Title, l.Songs[2].Artist));
        Assert.False(Charts.IsNetease(l.Songs[0].Id));
    }

    [Fact]
    public void Csv_groups_by_playlist_and_m3u_reads_extinf()
    {
        var lists = PlaylistImport.File("x.csv", "Playlist name,Track name,Artist name,Duration (ms)\nA,\"Hi, there\",X;Y,200000\nB,Two,Z,3:05\n");
        Assert.Equal(["A", "B"], lists.Select(l => l.Name));
        Assert.Equal(("Hi, there", "X / Y", 200000), (lists[0].Songs[0].Title, lists[0].Songs[0].Artist, lists[0].Songs[0].DurationMs));
        Assert.Equal(185000, lists[1].Songs[0].DurationMs);
        var m = PlaylistImport.File("mix.m3u", "#EXTM3U\n#EXTINF:215,周杰伦 - 晴天\nfile.mp3\n")[0];
        Assert.Equal(("晴天", "周杰伦", 215000), (m.Songs[0].Title, m.Songs[0].Artist, m.Songs[0].DurationMs));
    }
}
