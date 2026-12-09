using System.Net;
using System.Net.Http.Headers;

namespace GluSpot.Windows;

/// <summary>A song's file, read by Windows' player from a copy on this machine that fills while it plays. Given the
/// address itself, the player found its way in a FLAC by asking the server for piece after piece, and a jump took
/// seconds. Here four downloads fill the copy in pieces of 2 MB, from where the player reads onwards first; a read
/// of a piece no download has taken fetches that piece at once. Kept in a temporary file, deleted with the stream.</summary>
public sealed class CachedAudio : Stream
{
    private const int Chunk = 128 * 1024;
    private const int JobChunks = 16;
    private const int Workers = 4;

    private static readonly HttpClient Http = new(new SocketsHttpHandler { UseCookies = false, AllowAutoRedirect = true, MaxConnectionsPerServer = 16 })
    {
        Timeout = Timeout.InfiniteTimeSpan,
    };
    private static readonly string Folder = Path.Combine(Path.GetTempPath(), "GluSpot", "audio");
    private static int _swept;

    private readonly Uri _url;
    private readonly IReadOnlyDictionary<string, string>? _headers;
    private readonly long _length;
    private readonly bool[] _have;
    /// <summary>Pieces a download has taken and not yet written.</summary>
    private readonly bool[] _taken;
    private readonly string _path;
    private readonly FileStream _file;
    private readonly object _gate = new();
    private readonly CancellationTokenSource _life = new();
    /// <summary>Where each download is now: a read waiting further into a download's piece fetches its part at once.</summary>
    private readonly List<long[]> _cursors = [];
    /// <summary>Pieces being fetched at once for a waiting read.</summary>
    private readonly HashSet<long> _rushing = [];
    private long _pos;
    private int _failures;
    private bool _closed;

    private CachedAudio(Uri url, IReadOnlyDictionary<string, string>? headers, long length)
    {
        _url = url;
        _headers = headers;
        _length = length;
        _have = new bool[(length + Chunk - 1) / Chunk];
        _taken = new bool[_have.Length];
        Directory.CreateDirectory(Folder);
        _path = Path.Combine(Folder, Guid.NewGuid().ToString("N") + ".part");
        _file = new FileStream(_path, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None, 1, FileOptions.DeleteOnClose);
        _file.SetLength(length);
    }

    public static string? MimeOf(string type, Uri url)
    {
        var t = type.Trim().ToLowerInvariant();
        if (t.Length == 0) t = Path.GetExtension(url.AbsolutePath).TrimStart('.').ToLowerInvariant();
        return t switch
        {
            "flac" => "audio/flac",
            "mp3" => "audio/mpeg",
            "m4a" or "mp4" or "aac" => "audio/mp4",
            "ogg" => "audio/ogg",
            "wav" => "audio/wav",
            _ => null,
        };
    }

    /// <summary>The file at <paramref name="url"/>, its download begun; null when the server does not give it in
    /// pieces or say how long it is (the player is then given the address itself).</summary>
    public static async Task<CachedAudio?> OpenAsync(Uri url, IReadOnlyDictionary<string, string>? headers, CancellationToken ct)
    {
        Sweep();
        var response = await Http.SendAsync(Request(url, headers, 0, JobChunks), HttpCompletionOption.ResponseHeadersRead, ct);
        var length = response.Content.Headers.ContentRange?.Length;
        if (response.StatusCode != HttpStatusCode.PartialContent || length is not > 0)
        {
            response.Dispose();
            return null;
        }
        var audio = new CachedAudio(url, headers, length.Value);
        var first = (int)Math.Min(JobChunks, audio.Count);
        for (var i = 0; i < first; i++) audio._taken[i] = true;
        _ = Task.Run(async () =>
        {
            try { await audio.ReceiveAsync(response, 0, first); }
            catch (Exception e) when (e is HttpRequestException or IOException or OperationCanceledException) { audio.Release(0, first); }
            await audio.WorkAsync();
        });
        for (var i = 1; i < Workers; i++) _ = Task.Run(audio.WorkAsync);
        return audio;
    }

    /// <summary>Copies left by a run that ended without closing them.</summary>
    private static void Sweep()
    {
        if (Interlocked.Exchange(ref _swept, 1) == 1) return;
        try
        {
            if (!Directory.Exists(Folder)) return;
            foreach (var f in Directory.EnumerateFiles(Folder, "*.part"))
                try { File.Delete(f); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
        catch (IOException) { }
    }

    private static HttpRequestMessage Request(Uri url, IReadOnlyDictionary<string, string>? headers, long chunk, int count)
    {
        var r = new HttpRequestMessage(HttpMethod.Get, url);
        if (headers is not null) foreach (var (k, v) in headers) r.Headers.TryAddWithoutValidation(k, v);
        r.Headers.Range = new RangeHeaderValue(chunk * Chunk, (chunk + count) * Chunk - 1);
        return r;
    }

    private long Count => _have.LongLength;
    private int SizeOf(long chunk) => (int)Math.Min(Chunk, _length - chunk * Chunk);

    /// <summary>One download: piece after piece, from where the player reads onwards, until none is left.</summary>
    private async Task WorkAsync()
    {
        while (true)
        {
            long start;
            int count;
            lock (_gate)
            {
                if (_closed || _failures > 12) return;
                (start, count) = Take(_pos / Chunk, JobChunks);
                if (count == 0) return;
            }
            if (!await FetchAsync(start, count)) await Task.Delay(Math.Min(3000, 300 * _failures));
        }
    }

    /// <summary>Up to <paramref name="most"/> missing pieces in a row that no download has, the first of them at or
    /// after <paramref name="from"/> (else from the start), taken.</summary>
    private (long Start, int Count) Take(long from, int most)
    {
        var start = -1L;
        for (var i = from; i < Count && start < 0; i++) if (!_have[i] && !_taken[i]) start = i;
        for (var i = 0L; i < Math.Min(from, Count) && start < 0; i++) if (!_have[i] && !_taken[i]) start = i;
        if (start < 0) return (0, 0);
        var count = 0;
        while (count < most && start + count < Count && !_have[start + count] && !_taken[start + count])
        {
            _taken[start + count] = true;
            count++;
        }
        return (start, count);
    }

    private void Release(long start, int count)
    {
        lock (_gate)
        {
            for (var i = start; i < start + count && i < Count; i++) _taken[i] = false;
            Monitor.PulseAll(_gate);
        }
    }

    /// <summary>Downloads pieces taken; false (and they are let go) when the server could not be read.</summary>
    private async Task<bool> FetchAsync(long start, int count)
    {
        try
        {
            var response = await Http.SendAsync(Request(_url, _headers, start, count), HttpCompletionOption.ResponseHeadersRead, _life.Token);
            if (response.StatusCode != HttpStatusCode.PartialContent) { response.Dispose(); throw new HttpRequestException("no range"); }
            await ReceiveAsync(response, start, count);
            return true;
        }
        catch (Exception e) when (e is HttpRequestException or IOException or OperationCanceledException)
        {
            lock (_gate) _failures++;
            Release(start, count);
            return false;
        }
    }

    private async Task ReceiveAsync(HttpResponseMessage response, long start, int count, bool rush = false)
    {
        using var _ = response;
        var cursor = new[] { start };
        if (!rush) lock (_gate) _cursors.Add(cursor);
        try
        {
            await ReceiveAsync(response, start, count, rush, cursor);
        }
        finally
        {
            if (!rush) lock (_gate) _cursors.Remove(cursor);
        }
    }

    private async Task ReceiveAsync(HttpResponseMessage response, long start, int count, bool rush, long[] cursor)
    {
        await using var body = await response.Content.ReadAsStreamAsync(_life.Token);
        var buffer = new byte[Chunk];
        for (var chunk = start; chunk < start + count; chunk++)
        {
            cursor[0] = chunk;
            var size = SizeOf(chunk);
            var got = 0;
            while (got < size)
            {
                var n = await body.ReadAsync(buffer.AsMemory(got, size - got), _life.Token);
                if (n == 0) throw new IOException("ended early");
                got += n;
            }
            lock (_gate)
            {
                if (_closed) return;
                if (!_have[chunk])
                {
                    _file.Position = chunk * Chunk;
                    _file.Write(buffer, 0, size);
                    _have[chunk] = true;
                }
                if (!rush) _taken[chunk] = false;
                _failures = 0;
                Monitor.PulseAll(_gate);
            }
        }
    }

    private async Task RushAsync(long chunk)
    {
        try
        {
            var count = (int)Math.Min(2, Count - chunk);
            var response = await Http.SendAsync(Request(_url, _headers, chunk, count), HttpCompletionOption.ResponseHeadersRead, _life.Token);
            if (response.StatusCode != HttpStatusCode.PartialContent) { response.Dispose(); return; }
            await ReceiveAsync(response, chunk, count, rush: true);
        }
        catch (Exception e) when (e is HttpRequestException or IOException or OperationCanceledException) { }
        finally
        {
            lock (_gate) { _rushing.Remove(chunk); Monitor.PulseAll(_gate); }
        }
    }

    public override int Read(byte[] buffer, int offset, int count)
    {
        if (count <= 0) return 0;
        lock (_gate)
        {
            if (_closed) return 0;
            if (_pos >= _length) return 0;
            var chunk = _pos / Chunk;
            while (!_have[chunk])
            {
                if (_closed) return 0;
                if (_failures > 12) throw new IOException("the song could not be downloaded");
                // No download has this piece: fetch it (and the next) at once.
                if (!_taken[chunk])
                {
                    var (start, n) = Take(chunk, 2);
                    if (n > 0) _ = Task.Run(() => FetchAsync(start, n));
                }
                // A download has it, but further on than it is now: fetched at once as well.
                else if (!_cursors.Any(c => chunk - c[0] is >= 0 and <= 1) && _rushing.Add(chunk))
                {
                    _ = Task.Run(() => RushAsync(chunk));
                }
                Monitor.Wait(_gate, 250);
            }
            // As far as the chunks run unbroken.
            var end = _pos + count;
            var last = chunk;
            while ((last + 1) * Chunk < end && last + 1 < Count && _have[last + 1]) last++;
            var take = (int)Math.Min(count, Math.Min(_length, (last + 1) * Chunk) - _pos);
            _file.Position = _pos;
            var read = _file.Read(buffer, offset, take);
            _pos += read;
            return read;
        }
    }

    public override bool CanRead => true;
    public override bool CanSeek => true;
    public override bool CanWrite => false;
    public override long Length => _length;

    public override long Position
    {
        get => _pos;
        set { lock (_gate) _pos = Math.Clamp(value, 0, _length); }
    }

    public override long Seek(long offset, SeekOrigin origin)
    {
        Position = origin switch
        {
            SeekOrigin.Begin => offset,
            SeekOrigin.Current => _pos + offset,
            _ => _length + offset,
        };
        return _pos;
    }

    public override void Flush() { }
    public override void SetLength(long value) => throw new NotSupportedException();
    public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            lock (_gate)
            {
                if (_closed) return;
                _closed = true;
                _life.Cancel();
                Monitor.PulseAll(_gate);
                _file.Dispose();
            }
        }
        base.Dispose(disposing);
    }
}
