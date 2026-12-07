using GluSpot.Core.Net;
using GluSpot.Core.Playback;

namespace GluSpot.Core.Tests;

public class PlayQueueTests
{
    private static Song S(string id) => new(id, id, "", "", "", 0);

    [Fact]
    public void Plays_from_the_chosen_song_and_wraps()
    {
        var q = new PlayQueue();
        Assert.Equal("b", q.Play([S("a"), S("b"), S("c")], 1)!.Id);
        Assert.Equal("c", q.Next()!.Id);
        Assert.Equal("a", q.Next()!.Id);
        Assert.Equal("c", q.Previous()!.Id);
    }

    [Fact]
    public void Empty_queue_has_nothing()
    {
        var q = new PlayQueue();
        Assert.Null(q.Play([], 3));
        Assert.Null(q.Next());
        Assert.Null(q.Previous());
        Assert.Null(q.RemoveCurrent());
    }

    [Fact]
    public void Removing_an_unplayable_song_moves_to_the_next()
    {
        var q = new PlayQueue();
        q.Play([S("a"), S("b"), S("c")], 2);
        Assert.Equal("a", q.RemoveCurrent()!.Id);
        Assert.Equal(2, q.Songs.Count);
        q.Play([S("x")], 0);
        Assert.Null(q.RemoveCurrent());
    }

    [Fact]
    public void Start_is_clamped_and_changes_are_announced()
    {
        var q = new PlayQueue();
        var changes = 0;
        q.Changed += (_, _) => changes++;
        Assert.Equal("b", q.Play([S("a"), S("b")], 9)!.Id);
        q.Next();
        Assert.Equal(2, changes);
    }
}

public class PlayQueueInsertTests
{
    private static GluSpot.Core.Net.Song S(string id) => new(id, id, "", "", "", 1000);

    [Fact]
    public void InsertNextGoesAfterCurrentAndMovesDuplicates()
    {
        var q = new GluSpot.Core.Playback.PlayQueue();
        q.Play([S("a"), S("b"), S("c"), S("d")], 1);
        q.InsertNext(S("d"));
        Assert.Equal(["a", "b", "d", "c"], q.Songs.Select(s => s.Id));
        q.InsertNext(S("a"));
        Assert.Equal(["b", "a", "d", "c"], q.Songs.Select(s => s.Id));
        Assert.Equal("b", q.Current!.Id);
        var empty = new GluSpot.Core.Playback.PlayQueue();
        empty.InsertNext(S("x"));
        Assert.Equal("x", empty.Current!.Id);
    }
}
