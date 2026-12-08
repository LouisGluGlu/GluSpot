using GluSpot.Core.Net;

namespace GluSpot.Core.Playback;

/// <summary>The play queue: an ordered list of songs and the current position. Pure state; the
/// Windows player asks it what to play and reports back when a song ends.</summary>
public sealed class PlayQueue
{
    private readonly List<Song> _songs = [];

    public IReadOnlyList<Song> Songs => _songs;
    public int Index { get; private set; } = -1;
    public Song? Current => Index >= 0 && Index < _songs.Count ? _songs[Index] : null;

    public event EventHandler? Changed;

    /// <summary>Replaces the queue with <paramref name="songs"/> and starts at <paramref name="start"/>.</summary>
    public Song? Play(IEnumerable<Song> songs, int start)
    {
        _songs.Clear();
        _songs.AddRange(songs);
        Index = _songs.Count == 0 ? -1 : Math.Clamp(start, 0, _songs.Count - 1);
        Changed?.Invoke(this, EventArgs.Empty);
        return Current;
    }

    /// <summary>Moves to <paramref name="index"/> in the same queue (a double-click in 播放列表).</summary>
    public Song? Jump(int index)
    {
        if (index < 0 || index >= _songs.Count) return Current;
        Index = index;
        Changed?.Invoke(this, EventArgs.Empty);
        return Current;
    }

    /// <summary>Puts <paramref name="song"/> right after the current song (下一首播放); an empty queue starts with it.
    /// A copy already further on moves up rather than doubling.</summary>
    public void InsertNext(Song song)
    {
        var existing = _songs.FindIndex(s => s.Id == song.Id);
        if (existing >= 0 && existing == Index) return;
        if (existing >= 0)
        {
            _songs.RemoveAt(existing);
            if (existing < Index) Index--;
        }
        if (Index < 0) { _songs.Add(song); Index = _songs.Count - 1; }
        else _songs.Insert(Index + 1, song);
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Adds songs at the end (私人漫游's next batch), skipping any already in the queue.</summary>
    public int Append(IEnumerable<Song> songs)
    {
        var added = 0;
        foreach (var s in songs)
        {
            if (_songs.Exists(x => x.Id == s.Id)) continue;
            _songs.Add(s);
            added++;
        }
        if (added > 0) Changed?.Invoke(this, EventArgs.Empty);
        return added;
    }

    /// <summary>Moves on; at the end the queue wraps to the first song (sequential playback).</summary>
    public Song? Next()
    {
        if (_songs.Count == 0) return null;
        Index = (Index + 1) % _songs.Count;
        Changed?.Invoke(this, EventArgs.Empty);
        return Current;
    }

    public Song? Previous()
    {
        if (_songs.Count == 0) return null;
        Index = (Index - 1 + _songs.Count) % _songs.Count;
        Changed?.Invoke(this, EventArgs.Empty);
        return Current;
    }

    /// <summary>Puts <paramref name="song"/> in the current song's place (a chart entry matched to its NetEase copy).</summary>
    public void ReplaceCurrent(Song song)
    {
        if (Current is null) return;
        _songs[Index] = song;
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Drops a song that cannot be played and stays at the same position, which is now
    /// the following song. Returns that song, or null when the queue is empty.</summary>
    public Song? RemoveCurrent()
    {
        if (Current is null) return null;
        _songs.RemoveAt(Index);
        if (_songs.Count == 0) Index = -1;
        else if (Index >= _songs.Count) Index = 0;
        Changed?.Invoke(this, EventArgs.Empty);
        return Current;
    }
}
