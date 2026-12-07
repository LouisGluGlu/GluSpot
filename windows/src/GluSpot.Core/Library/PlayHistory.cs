using System.Text.Json;
using GluSpot.Core.Net;

namespace GluSpot.Core.Library;

/// <summary>Every song actually listened to on this computer, newest first, with how many times; and the time
/// heard per platform. Kept in the app's own folder; nothing leaves the machine (the Apple app's
/// <c>PlayHistory</c>, Android PlayHistory.kt).</summary>
public sealed class PlayHistory
{
    public sealed record Entry(Song Song, DateTime PlayedAt, int Count, DateTime FirstAt);

    public const int Limit = 20_000;
    private readonly string _file;
    private readonly string _listenFile;
    private readonly List<Entry> _entries;
    private readonly Dictionary<string, long> _listenMs;
    private long _partial;
    private long _unsaved;

    public IReadOnlyList<Entry> Entries => _entries;
    public IReadOnlyDictionary<string, long> ListenMs => _listenMs;
    public event EventHandler? Changed;

    public PlayHistory(string folder)
    {
        _file = Path.Combine(folder, "play_history.json");
        _listenFile = Path.Combine(folder, "listen_ms.json");
        _entries = Read<List<Entry>>(_file) ?? [];
        _listenMs = Read<Dictionary<string, long>>(_listenFile) ?? [];
    }

    private static T? Read<T>(string path)
    {
        try { return File.Exists(path) ? JsonSerializer.Deserialize<T>(File.ReadAllText(path)) : default; }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return default; }
    }

    private static void Write<T>(string path, T value)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            var tmp = path + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(value));
            File.Move(tmp, path, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    /// <summary>One more listen: the song moves to the top and its count goes up.</summary>
    public void Record(Song song, DateTime? at = null)
    {
        if (song.Id.Length == 0) return;
        var now = at ?? DateTime.Now;
        var old = _entries.FirstOrDefault(e => e.Song.Id == song.Id);
        _entries.RemoveAll(e => e.Song.Id == song.Id);
        _entries.Insert(0, new Entry(song, now, (old?.Count ?? 0) + 1, old?.FirstAt ?? now));
        if (_entries.Count > Limit) _entries.RemoveRange(Limit, _entries.Count - Limit);
        var copy = _entries.ToList();
        _ = Task.Run(() => Write(_file, copy));
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Time really heard. Counted by the second, saved every fifteen.</summary>
    public void Heard(long ms, string id)
    {
        _partial += ms;
        if (_partial < 1000) return;
        var p = Platform(id);
        _listenMs[p] = (_listenMs.TryGetValue(p, out var v) ? v : 0) + _partial;
        _unsaved += _partial;
        _partial = 0;
        if (_unsaved >= 15_000)
        {
            _unsaved = 0;
            Write(_listenFile, _listenMs);
        }
    }

    public void Flush() => Write(_listenFile, _listenMs);

    public long TotalMs => _listenMs.Values.Sum();

    public static string Platform(string id) =>
        id.StartsWith("qq:", StringComparison.Ordinal) ? "qq" : id.Length > 0 && id.All(char.IsAsciiDigit) ? "netease" : "other";

    /// <summary>再听一次: played more than once, most-played first, beyond the last few.</summary>
    public IReadOnlyList<Song> Again
    {
        get
        {
            var older = _entries.Skip(8).ToList();
            var often = older.Where(e => e.Count >= 2).OrderByDescending(e => e.Count).ToList();
            return (often.Count == 0 ? older : often).Take(20).Select(e => e.Song).ToList();
        }
    }
}
