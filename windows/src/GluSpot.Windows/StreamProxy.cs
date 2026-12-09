using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Text;

namespace GluSpot.Windows;

/// <summary>Audio that its server only gives with headers of its own (Bilibili wants its Referer and a browser's
/// User-Agent), which Windows' player cannot send: served on this machine's loopback, each request passed on with
/// those headers and its Range, trying the next server when one cannot be reached. Only 127.0.0.1 is listened on.</summary>
public static class StreamProxy
{
    private sealed record Entry(IReadOnlyList<string> Urls, IReadOnlyDictionary<string, string> Headers, string Type);

    private static readonly ConcurrentDictionary<string, Entry> Entries = new();
    private static readonly HttpClient Http = new(new HttpClientHandler { UseCookies = false, AllowAutoRedirect = true })
    {
        Timeout = Timeout.InfiniteTimeSpan,
    };
    private static readonly object Gate = new();
    private static TcpListener? _listener;
    private static int _port;

    /// <summary>A loopback address that plays <paramref name="urls"/> (the first that answers) with <paramref name="headers"/>.</summary>
    public static Uri Wrap(IReadOnlyList<string> urls, IReadOnlyDictionary<string, string> headers, string type = "audio/mp4")
    {
        Start();
        var id = Guid.NewGuid().ToString("N");
        Entries[id] = new Entry(urls, headers, type);
        // Old entries are dropped once there are many: a song played long ago is not asked for again.
        if (Entries.Count > 64) foreach (var k in Entries.Keys.Take(Entries.Count - 64)) Entries.TryRemove(k, out _);
        return new Uri($"http://127.0.0.1:{_port}/{id}");
    }

    private static void Start()
    {
        lock (Gate)
        {
            if (_listener is not null) return;
            var l = new TcpListener(IPAddress.Loopback, 0);
            l.Start();
            _port = ((IPEndPoint)l.LocalEndpoint).Port;
            _listener = l;
            _ = Task.Run(AcceptAsync);
        }
    }

    private static async Task AcceptAsync()
    {
        while (true)
        {
            TcpClient c;
            try { c = await _listener!.AcceptTcpClientAsync(); }
            catch (Exception) { return; }
            _ = Task.Run(() => ServeAsync(c));
        }
    }

    private static async Task ServeAsync(TcpClient client)
    {
        using var _ = client;
        client.NoDelay = true;
        try
        {
            var net = client.GetStream();
            var head = await ReadHeadAsync(net);
            if (head is null) return;
            var lines = head.Split("\r\n");
            var first = lines[0].Split(' ');
            if (first.Length < 2) return;
            var method = first[0];
            var id = first[1].TrimStart('/').Split('?')[0];
            var range = lines.Skip(1).FirstOrDefault(h => h.StartsWith("Range:", StringComparison.OrdinalIgnoreCase))?[6..].Trim();
            if (!Entries.TryGetValue(id, out var entry) || method is not ("GET" or "HEAD"))
            {
                await WriteAsync(net, "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                return;
            }
            HttpResponseMessage? resp = null;
            foreach (var url in entry.Urls)
            {
                try
                {
                    var r = new HttpRequestMessage(method == "HEAD" ? HttpMethod.Head : HttpMethod.Get, url);
                    foreach (var (k, v) in entry.Headers) r.Headers.TryAddWithoutValidation(k, v);
                    if (range is not null) r.Headers.TryAddWithoutValidation("Range", range);
                    using var connect = new CancellationTokenSource(TimeSpan.FromSeconds(8));
                    var got = await Http.SendAsync(r, HttpCompletionOption.ResponseHeadersRead, connect.Token);
                    if (got.IsSuccessStatusCode) { resp = got; break; }
                    got.Dispose();
                }
                catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { }
            }
            if (resp is null)
            {
                await WriteAsync(net, "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                return;
            }
            using (resp)
            {
                var status = (int)resp.StatusCode;
                var b = new StringBuilder($"HTTP/1.1 {status} {(status == 206 ? "Partial Content" : "OK")}\r\n");
                b.Append("Content-Type: ").Append(entry.Type).Append("\r\n");
                if (resp.Content.Headers.ContentLength is { } length) b.Append("Content-Length: ").Append(length).Append("\r\n");
                if (resp.Content.Headers.ContentRange is { } cr) b.Append("Content-Range: ").Append(cr).Append("\r\n");
                b.Append("Accept-Ranges: bytes\r\nConnection: close\r\n\r\n");
                await WriteAsync(net, b.ToString());
                if (method == "GET")
                {
                    await using var body = await resp.Content.ReadAsStreamAsync();
                    await body.CopyToAsync(net);
                }
            }
        }
        catch (Exception e) when (e is IOException or SocketException or HttpRequestException or ObjectDisposedException or TaskCanceledException) { }
    }

    private static async Task<string?> ReadHeadAsync(NetworkStream net)
    {
        var buffer = new byte[16 * 1024];
        var count = 0;
        while (count < buffer.Length)
        {
            var n = await net.ReadAsync(buffer.AsMemory(count));
            if (n == 0) return null;
            count += n;
            var text = Encoding.ASCII.GetString(buffer, 0, count);
            var end = text.IndexOf("\r\n\r\n", StringComparison.Ordinal);
            if (end >= 0) return text[..end];
        }
        return null;
    }

    private static Task WriteAsync(NetworkStream net, string text) => net.WriteAsync(Encoding.ASCII.GetBytes(text)).AsTask();
}
