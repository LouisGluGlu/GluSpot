using GluSpot.Core.Library;
using GluSpot.Core.Net;

namespace GluSpot.Core.Tests;

public class GsStoreTests
{
    private static long _clock = 1_000_000;

    public GsStoreTests() => GsClock.Now = () => ++_clock;

    private static Song S(string id, string title, string artist = "周杰伦") => new(id, title, artist, "专辑", "art/" + id, 240_000);

    private static PlSource Ne(string id, string name, int n = 0) => new("netease", id, name, Count: n);

    [Fact]
    public void Keys_ignore_case_brackets_width_and_featured_artists()
    {
        Assert.Equal(GsSong.KeyOf("晴天", "周杰伦"), GsSong.KeyOf("晴天 (Live)", "周杰伦/五月天"));
        Assert.Equal(GsSong.KeyOf("Hello World", "ADELE"), GsSong.KeyOf("ｈｅｌｌｏ　world", "Adele & Someone"));
        Assert.NotEqual(GsSong.KeyOf("晴天", "周杰伦"), GsSong.KeyOf("雨天", "周杰伦"));
    }

    [Fact]
    public void Starts_with_favorites_and_mirrors_each_platform_list_once()
    {
        var store = new GsStore(null);
        Assert.Equal(GsStore.Favorites, store.Lists[0].Id);
        store.Mirror([Ne("1", "我喜欢"), new PlSource("qq", GluSpot.Core.Net.QqMusic.Liked, "我喜欢")]);
        store.Mirror([Ne("1", "我喜欢")]);
        Assert.Equal(3, store.Lists.Count);
        Assert.Contains(store.Lists, l => l.Id == "src:qq:qq:dir:201");
    }

    [Fact]
    public void A_platform_rename_follows_unless_renamed_here()
    {
        var store = new GsStore(null);
        store.Mirror([Ne("1", "旧名")]);
        store.Mirror([Ne("1", "新名")]);
        Assert.Equal("新名", store.List("src:netease:1")!.Name);
        store.Rename("src:netease:1", "我的名字");
        store.Mirror([Ne("1", "又一个名")]);
        Assert.Equal("我的名字", store.List("src:netease:1")!.Name);
    }

    [Fact]
    public void Pull_puts_new_songs_on_top_keeps_removals_and_drops_only_when_asked()
    {
        var store = new GsStore(null);
        var src = Ne("1", "歌单");
        store.Mirror([src]);
        var id = GsStore.MirrorId(src);
        var first = store.Pull(id, src, [GsSong.Of(S("a", "晴天")), GsSong.Of(S("b", "七里香"))], drop: false);
        Assert.Equal(2, first.Added.Count);
        Assert.Equal(["晴天", "七里香"], store.List(id)!.LiveSongs.Select(s => s.Title));
        store.Remove(id, GsSong.KeyOf("七里香", "周杰伦"));
        var again = store.Pull(id, src, [GsSong.Of(S("a", "晴天")), GsSong.Of(S("b", "七里香"))], drop: false);
        Assert.Empty(again.Added);
        Assert.Single(store.List(id)!.LiveSongs);
        // The platform no longer has 晴天: kept unless removals are followed.
        var kept = new GsStore(null);
        kept.Mirror([src]);
        kept.Pull(id, src, [GsSong.Of(S("a", "晴天"))], drop: false);
        kept.Pull(id, src, [], drop: false);
        Assert.Single(kept.List(id)!.LiveSongs);
        var dropped = store.Pull(id, src, [], drop: true);
        Assert.Equal(1, dropped.Gone);
        Assert.Empty(store.List(id)!.LiveSongs);
    }

    [Fact]
    public void A_song_known_by_its_platform_id_is_not_added_twice()
    {
        var store = new GsStore(null);
        var src = Ne("1", "歌单");
        store.Mirror([src]);
        var id = GsStore.MirrorId(src);
        store.Pull(id, src, [GsSong.Of(S("a", "晴天"))], drop: false);
        var renamed = GsSong.Of(S("a", "晴天（重制版）", "Jay Chou"));
        var r = store.Pull(id, src, [renamed], drop: false);
        Assert.Empty(r.Added);
        Assert.Single(store.List(id)!.LiveSongs);
    }

    [Fact]
    public void Merge_keeps_one_of_each_song_and_both_sources_and_undo_takes_it_back()
    {
        var store = new GsStore(null);
        var log = new UndoLog();
        PlSource a = Ne("1", "甲"), b = new("qq", "qq:tid:9", "乙");
        store.Mirror([a, b]);
        string ia = GsStore.MirrorId(a), ib = GsStore.MirrorId(b);
        store.Pull(ia, a, [GsSong.Of(S("1", "晴天")), GsSong.Of(S("2", "七里香"))], drop: false);
        store.Pull(ib, b, [GsSong.Of(S("qq:m1::5", "晴天")), GsSong.Of(S("qq:m2::6", "稻香"))], drop: false);
        var m = store.Recorded(log, "merge", ib, "并入", () => store.Merge(ia, ib, remove: true));
        Assert.Equal(1, m.Same);
        Assert.Single(m.Added);
        var into = store.List(ib)!;
        Assert.Equal(3, into.LiveSongs.Count);
        Assert.Equal(2, into.Sources.Count);
        Assert.False(store.List(ia)!.Alive);
        var sunny = into.Songs.Single(s => s.Title == "晴天");
        Assert.Equal("1", sunny.Ids["netease"]);
        Assert.Equal("qq:m1::5", sunny.Ids["qq"]);

        store.Revert(log.Pop()!);
        Assert.Equal(2, store.List(ib)!.LiveSongs.Count);
        Assert.Single(store.List(ib)!.Sources);
        Assert.True(store.List(ia)!.Alive);
    }

    [Fact]
    public void Split_takes_a_source_back_out_and_brings_its_list_back()
    {
        var store = new GsStore(null);
        PlSource a = Ne("1", "甲"), b = Ne("2", "乙");
        store.Mirror([a, b]);
        string ia = GsStore.MirrorId(a), ib = GsStore.MirrorId(b);
        var songsA = new[] { GsSong.Of(S("1", "晴天")), GsSong.Of(S("2", "七里香")) };
        store.Pull(ia, a, songsA, drop: false);
        store.Pull(ib, b, [GsSong.Of(S("1", "晴天")), GsSong.Of(S("3", "稻香"))], drop: false);
        store.Merge(ia, ib, remove: true);
        var r = store.Split(ib, a, songsA);
        Assert.Equal(ia, r.Id);
        Assert.Equal(1, r.Taken);
        Assert.Equal(1, r.Shared);
        Assert.True(store.List(ia)!.Alive);
        Assert.Equal(["晴天", "稻香"], store.List(ib)!.LiveSongs.Select(s => s.Title).Order());
    }

    [Fact]
    public void The_document_round_trips_and_two_copies_merge_without_loss()
    {
        var store = new GsStore(null);
        var id = store.Create("我的");
        store.AddAll(id, [GsSong.Of(S("1", "晴天")) with { From = ["netease:1"] }]);
        var text = GsDocument.ToJson(store.Lists);
        var back = GsDocument.FromJson(text);
        Assert.Equal(store.Lists.Count, back.Count);
        Assert.Equal(store.List(id), back.Single(l => l.Id == id));

        var other = back.Select(l => l.Id == id ? l with { Name = "改过", UpdatedAt = l.UpdatedAt + 10, Songs = l.Songs.Add(GsSong.Of(S("2", "稻香"), 5)) } : l).ToList();
        var merged = GsDocument.Merge(store.Lists, other).Single(l => l.Id == id);
        Assert.Equal("改过", merged.Name);
        Assert.Equal(2, merged.Songs.Count);
    }

    [Fact]
    public void Trash_leaves_out_lists_that_are_back_and_restore_as_new_takes_a_free_name()
    {
        var store = new GsStore(null);
        var src = Ne("1", "歌单");
        store.Mirror([src]);
        var id = GsStore.MirrorId(src);
        store.Delete(id);
        Assert.Single(store.Trash());
        var again = store.RestoreAsNew(src, [GsSong.Of(S("1", "晴天"))]);
        Assert.Empty(store.Trash());
        Assert.Equal("歌单", store.List(again)!.Name);
        Assert.Equal("歌单1", store.FreeName("歌单"));
    }

    [Fact]
    public void Undo_of_an_add_takes_the_songs_out_again()
    {
        var store = new GsStore(null);
        var log = new UndoLog();
        var id = store.Create("我的");
        store.Recorded(log, "add", id, "加入", () => store.AddAll(id, [GsSong.Of(S("1", "晴天"))], revive: true));
        Assert.Single(store.List(id)!.LiveSongs);
        store.Revert(log.Pop()!);
        Assert.Empty(store.List(id)!.LiveSongs);
    }

    [Fact]
    public void Saves_to_its_file_and_reads_it_back()
    {
        var file = Path.Combine(Path.GetTempPath(), "gs-" + Guid.NewGuid().ToString("N") + ".json");
        try
        {
            var store = new GsStore(file);
            var id = store.Create("留下来");
            var again = new GsStore(file);
            Assert.Equal("留下来", again.List(id)!.Name);
        }
        finally { File.Delete(file); }
    }
}
