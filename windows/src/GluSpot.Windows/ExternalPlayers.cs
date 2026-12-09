using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using GluSpot.Core.Net;
using Windows.Media.Control;

namespace GluSpot.Windows;

/// <summary>What happened to another player: it began playing (or went on to another song while playing), its song or
/// its play state changed, or it went away (closed).</summary>
public enum ExternalChange { Playing, Song, State, Gone }

/// <summary>Another music app on this computer (网易云音乐 / QQ 音乐 desktop) as Windows' media sessions report it: its song,
/// whether it plays, and where it is. QQ 音乐 gives its position to Windows; 网易云音乐 does not, so its position comes from
/// the player itself over its debugging port (<see cref="NeteaseBridge"/>) when it was opened with one, and is otherwise
/// counted from the moment its song was seen to begin.</summary>
public sealed partial class ExternalPlayer
{
    internal ExternalPlayer(GlobalSystemMediaTransportControlsSession session, string app)
    {
        Session = session;
        App = app;
    }

    internal GlobalSystemMediaTransportControlsSession Session { get; }

    /// <summary>"netease" or "qq".</summary>
    public string App { get; }
    public string Name => App == "netease" ? "网易云音乐" : "QQ 音乐";
    public string Title { get; private set; } = "";
    public string Artist { get; private set; } = "";
    public string Album { get; private set; } = "";
    /// <summary>The cover the player gave Windows, saved as a file (file:///…); empty until it has one.</summary>
    public string Cover { get; private set; } = "";
    public bool Playing { get; private set; }
    public TimeSpan Duration { get; internal set; }

    /// <summary>The position is the player's own (QQ's timeline, or 网易云 over its debugging port), not counted here.</summary>
    public bool Exact => App == "qq" ? _timeline : Bridge?.Live == true;

    /// <summary>The player can be told where to go: 网易云 over its debugging port. Windows' own request is ignored by
    /// both (measured), so QQ 音乐 cannot be moved from here.</summary>
    public bool Seekable => App == "netease" && Bridge?.Live == true;

    internal NeteaseBridge? Bridge { get; set; }

    private readonly object _gate = new();
    private TimeSpan _at;
    private DateTimeOffset _since = DateTimeOffset.UtcNow;
    private bool _timeline;

    public TimeSpan Position
    {
        get
        {
            lock (_gate)
            {
                var p = Playing ? _at + (DateTimeOffset.UtcNow - _since) : _at;
                if (p < TimeSpan.Zero) p = TimeSpan.Zero;
                return Duration > TimeSpan.Zero && p > Duration ? Duration : p;
            }
        }
    }

    private void Anchor(TimeSpan at, DateTimeOffset since)
    {
        lock (_gate) { _at = at; _since = since; }
    }

    /// <summary>Reads the song and the play state again; says what changed.</summary>
    internal async Task<ExternalChange?> ReadAsync()
    {
        string title = Title, artist = Artist, album = Album;
        GlobalSystemMediaTransportControlsSessionMediaProperties? media = null;
        try
        {
            media = await Session.TryGetMediaPropertiesAsync();
            if (media is not null)
            {
                title = media.Title ?? "";
                artist = media.Artist ?? "";
                album = media.AlbumTitle ?? "";
            }
        }
        catch (Exception e) when (e is COMException or InvalidOperationException) { }
        var playing = Session.GetPlaybackInfo()?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
        var song = title != Title || artist != Artist;
        var state = playing != Playing;
        ReadTimeline();
        // QQ 音乐 names the new song before it changes its picture: for a few looks after a new song the picture is read
        // again, and a different one replaces the first.
        if (song)
        {
            Cover = "";
            _coverLooks = 6;
        }
        var cover = false;
        if (_coverLooks > 0 && media?.Thumbnail is { } thumb)
        {
            _coverLooks--;
            var before = Cover;
            cover = await SaveCoverAsync(thumb) is { } file && file != before;
        }
        if (!song && !state) return cover ? ExternalChange.Song : null;
        if (song)
        {
            // A new song starts at its beginning; the timeline or the bridge say otherwise as soon as they can.
            Title = title;
            Artist = artist;
            Album = album;
            Duration = TimeSpan.Zero;
            Anchor(TimeSpan.Zero, DateTimeOffset.UtcNow);
        }
        else if (state)
        {
            // Paused or going on: what has played so far stays, and counting resumes from now.
            var p = Position;
            Anchor(p, DateTimeOffset.UtcNow);
        }
        Playing = playing;
        ReadTimeline();
        if (playing && (song || state)) return ExternalChange.Playing;
        return song ? ExternalChange.Song : ExternalChange.State;
    }

    private int _coverLooks;

    private async Task<string?> SaveCoverAsync(global::Windows.Storage.Streams.IRandomAccessStreamReference thumb)
    {
        try
        {
            using var stream = await thumb.OpenReadAsync();
            if (stream is null || stream.Size == 0 || stream.Size > 8 << 20) return null;
            var bytes = new byte[stream.Size];
            using (var reader = new global::Windows.Storage.Streams.DataReader(stream))
            {
                await reader.LoadAsync((uint)stream.Size);
                reader.ReadBytes(bytes);
            }
            var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GluSpot", "external");
            Directory.CreateDirectory(dir);
            // Named by what it shows: the same picture is the same file, a new one a new address.
            var path = Path.Combine(dir, Convert.ToHexString(System.Security.Cryptography.SHA1.HashData(bytes))[..16] + ".img");
            if (!File.Exists(path)) await File.WriteAllBytesAsync(path, bytes);
            File.SetLastWriteTimeUtc(path, DateTime.UtcNow);
            // Only the latest few are kept.
            foreach (var old in new DirectoryInfo(dir).GetFiles().OrderByDescending(f => f.LastWriteTimeUtc).Skip(8))
            {
                try { old.Delete(); } catch (IOException) { }
            }
            Cover = new Uri(path).AbsoluteUri;
            return Cover;
        }
        catch (Exception e) when (e is COMException or IOException or UnauthorizedAccessException or InvalidOperationException) { return null; }
    }

    /// <summary>QQ 音乐's own position, several times a second. 网易云 leaves it at zero.</summary>
    internal void ReadTimeline()
    {
        if (App != "qq") return;
        try
        {
            var t = Session.GetTimelineProperties();
            if (t is null || t.EndTime <= t.StartTime) { _timeline = false; return; }
            _timeline = true;
            Duration = t.EndTime - t.StartTime;
            var updated = t.LastUpdatedTime;
            // A stamp from before the song was seen (or none) is no stamp: the position is as of now.
            if (updated.Year < 2000 || updated > DateTimeOffset.UtcNow) updated = DateTimeOffset.UtcNow;
            Anchor(t.Position - t.StartTime, updated);
        }
        catch (Exception e) when (e is COMException or InvalidOperationException) { _timeline = false; }
    }

    /// <summary>A sample from 网易云 itself (its own progress event, about ten a second).</summary>
    internal void Sampled(double seconds, DateTimeOffset at) => Anchor(TimeSpan.FromSeconds(Math.Max(0, seconds)), at);

    public async Task TogglePauseAsync()
    {
        try { await Session.TryTogglePlayPauseAsync(); } catch (Exception e) when (e is COMException or InvalidOperationException) { }
    }

    public async Task PauseAsync()
    {
        try { await Session.TryPauseAsync(); } catch (Exception e) when (e is COMException or InvalidOperationException) { }
    }

    public async Task NextAsync()
    {
        try { await Session.TrySkipNextAsync(); } catch (Exception e) when (e is COMException or InvalidOperationException) { }
    }

    public async Task PreviousAsync()
    {
        try { await Session.TrySkipPreviousAsync(); } catch (Exception e) when (e is COMException or InvalidOperationException) { }
    }

    /// <summary>Moves the player to <paramref name="to"/> where it can be moved; the bar shows it there at once.</summary>
    public async Task<bool> SeekAsync(TimeSpan to)
    {
        if (Bridge is not { Live: true } bridge || !await bridge.SeekAsync(to.TotalSeconds)) return false;
        Anchor(to, DateTimeOffset.UtcNow);
        return true;
    }
}

/// <summary>Watches Windows' media sessions for 网易云音乐 and QQ 音乐 desktop.</summary>
public sealed class ExternalPlayers : IDisposable
{
    private GlobalSystemMediaTransportControlsSessionManager? _manager;
    private readonly Dictionary<GlobalSystemMediaTransportControlsSession, ExternalPlayer> _players = [];
    private readonly object _gate = new();
    private Timer? _tick;
    private readonly NeteaseBridge _bridge = new();

    /// <summary>Raised on a worker thread.</summary>
    public event Action<ExternalPlayer, ExternalChange>? Changed;

    public NeteaseBridge Netease => _bridge;

    public IReadOnlyList<ExternalPlayer> Players
    {
        get { lock (_gate) return [.. _players.Values]; }
    }

    public static string? AppOf(string? aumid)
    {
        var id = (aumid ?? "").ToLowerInvariant();
        if (id.Contains("cloudmusic")) return "netease";
        if (id.Contains("qqmusic")) return "qq";
        return null;
    }

    public async Task StartAsync()
    {
        try { _manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync(); }
        catch (Exception e) when (e is COMException or InvalidOperationException or UnauthorizedAccessException) { return; }
        _manager.SessionsChanged += (_, _) => _ = SyncAsync();
        _bridge.Sample += (seconds, at) =>
        {
            foreach (var p in Players) if (p.App == "netease") p.Sampled(seconds, at);
        };
        _bridge.LiveChanged += () =>
        {
            foreach (var p in Players) if (p.App == "netease") Changed?.Invoke(p, ExternalChange.State);
        };
        await SyncAsync();
        // Events alone missed changes from these players at times; a look twice a second keeps it right.
        _tick = new Timer(_ => _ = PollAsync(), null, 500, 500);
    }

    private async Task SyncAsync()
    {
        if (_manager is null) return;
        IReadOnlyList<GlobalSystemMediaTransportControlsSession> sessions;
        try { sessions = _manager.GetSessions(); }
        catch (COMException) { return; }
        var added = new List<ExternalPlayer>();
        var gone = new List<ExternalPlayer>();
        lock (_gate)
        {
            foreach (var s in sessions)
            {
                if (_players.ContainsKey(s) || AppOf(s.SourceAppUserModelId) is not { } app) continue;
                var p = new ExternalPlayer(s, app) { Bridge = app == "netease" ? _bridge : null };
                _players[s] = p;
                added.Add(p);
                s.MediaPropertiesChanged += (_, _) => _ = ReadAsync(p);
                s.PlaybackInfoChanged += (_, _) => _ = ReadAsync(p);
                s.TimelinePropertiesChanged += (_, _) => p.ReadTimeline();
            }
            foreach (var (s, p) in _players.ToList())
            {
                if (sessions.Contains(s)) continue;
                _players.Remove(s);
                gone.Add(p);
            }
        }
        foreach (var p in gone) Changed?.Invoke(p, ExternalChange.Gone);
        foreach (var p in added) await ReadAsync(p);
        _bridge.Wanted = Players.Any(p => p.App == "netease");
    }

    private readonly SemaphoreSlim _reading = new(1, 1);

    private async Task ReadAsync(ExternalPlayer p)
    {
        await _reading.WaitAsync();
        ExternalChange? change;
        try { change = await p.ReadAsync(); }
        finally { _reading.Release(); }
        if (change is { } c) Changed?.Invoke(p, c);
    }

    private async Task PollAsync()
    {
        foreach (var p in Players) await ReadAsync(p);
    }

    public void Dispose()
    {
        _tick?.Dispose();
        _bridge.Dispose();
    }
}

/// <summary>网易云音乐 desktop over its debugging port (CDP): its own progress events and its own seek, as 6.52's capture
/// did (api/capture/netease_js.py). The player has to have been opened with the port; <see cref="RelaunchAsync"/> opens it
/// so when the user asks. Only the loopback address is used.</summary>
public sealed partial class NeteaseBridge : IDisposable
{
    private const string Page = "orpheus://orpheus/pub/app.html";

    /// <summary>Reads NetEase's own progress slider (a range input in seconds, ~0.2 s steps, moved about once a second by
    /// its player): each change is timed as it happens, so the position between changes is counted from it. The page's
    /// native progress callback cannot be joined in this version without taking it from NetEase (measured on 3.1.42).
    /// Seek moves the slider as a keyboard user would: the value just short of the place, then one step on, which ends
    /// the change and makes NetEase seek there itself.</summary>
    private const string Script = """
(() => {
  const g = globalThis;
  const find = () => document.querySelector('.slider-default[aria-label="播放进度调节"] input[type=range]');
  let s = g.__gsNe2;
  if (!s) {
    s = g.__gsNe2 = {el: null, obs: null, v: null, at: 0, seen: false,
      watch(el) {
        if (s.obs) s.obs.disconnect();
        s.el = el; s.v = el.value; s.at = Date.now(); s.seen = false;
        s.obs = new MutationObserver(() => { if (el.value !== s.v) { s.v = el.value; s.at = Date.now(); s.seen = true; } });
        s.obs.observe(el, {attributes: true, attributeFilter: ['value', 'aria-valuetext']});
      },
      seek(to) {
        const el = find();
        if (!el) return false;
        const step = Number(el.step) || 0.25, max = Number(el.max) || 0;
        let v = Math.max(0, to - step);
        if (max > step) v = Math.min(v, max - 2 * step);
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, String(v));
        el.dispatchEvent(new Event('input', {bubbles: true}));
        el.focus();
        const key = t => el.dispatchEvent(new KeyboardEvent(t, {key: 'ArrowRight', code: 'ArrowRight', keyCode: 39, which: 39, bubbles: true, cancelable: true}));
        key('keydown'); key('keyup');
        el.blur();
        return true;
      }};
  }
  const el = find();
  if (!el) return {err: 'no-slider'};
  if (el !== s.el) s.watch(el);
  if (el.value !== s.v) { s.v = el.value; s.at = Date.now(); s.seen = true; }
  return s.seen ? {pos: Number(s.v), step: Number(el.step) || 0, at: s.at, now: Date.now()} : {none: true};
})()
""";

    private CancellationTokenSource? _run;
    private ClientWebSocket? _socket;
    private int _id;
    private readonly SemaphoreSlim _send = new(1, 1);
    private readonly Dictionary<int, TaskCompletionSource<JsonObject?>> _waiting = [];

    /// <summary>Seconds into the song and when, as NetEase reported it.</summary>
    public event Action<double, DateTimeOffset>? Sample;
    public event Action? LiveChanged;

    private bool _live;
    /// <summary>Connected and receiving NetEase's own progress.</summary>
    public bool Live
    {
        get => _live;
        private set { if (_live == value) return; _live = value; LiveChanged?.Invoke(); }
    }

    /// <summary>NetEase is open: the bridge looks for its port, and gives up when it closes.</summary>
    public bool Wanted
    {
        set
        {
            if (value && _run is null) { _run = new CancellationTokenSource(); _ = RunAsync(_run.Token); }
            else if (!value && _run is { } r) { r.Cancel(); _run = null; Live = false; }
        }
    }

    private async Task RunAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                if (Port() is { } port && await TargetAsync(port, ct) is { } ws)
                    await ConnectAsync(ws, ct);
            }
            catch (Exception e) when (e is WebSocketException or HttpRequestException or IOException or OperationCanceledException or InvalidOperationException or System.Text.Json.JsonException) { }
            Live = false;
            try { await Task.Delay(3000, ct); } catch (OperationCanceledException) { return; }
        }
    }

    /// <summary>The debugging port NetEase was opened with, read from its command line; none when it was opened normally.</summary>
    public static int? Port()
    {
        foreach (var p in Process.GetProcessesByName("cloudmusic"))
        {
            using (p)
            {
                if (CommandLine(p.Id) is { } line && PortArg().Match(line) is { Success: true } m && int.TryParse(m.Groups[1].Value, out var port))
                    return port;
            }
        }
        return null;
    }

    [GeneratedRegex(@"--remote-debugging-port(?:=|\s+)(\d+)")]
    private static partial Regex PortArg();

    private static async Task<Uri?> TargetAsync(int port, CancellationToken ct)
    {
        using var http = new HttpClient(new HttpClientHandler { UseProxy = false, AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(2) };
        var list = JsonNode.Parse(await http.GetStringAsync($"http://127.0.0.1:{port}/json", ct)) as JsonArray;
        foreach (var t in list ?? [])
        {
            if (t?["url"]?.GetValue<string>() != Page) continue;
            if (t["webSocketDebuggerUrl"]?.GetValue<string>() is { } u && Uri.TryCreate(u, UriKind.Absolute, out var uri)
                && uri.IsLoopback) return uri;
        }
        return null;
    }

    private async Task ConnectAsync(Uri target, CancellationToken ct)
    {
        using var ws = new ClientWebSocket();
        ws.Options.Proxy = null;
        await ws.ConnectAsync(target, ct);
        _socket = ws;
        var reading = ReadLoopAsync(ws, ct);
        try
        {
            while (!ct.IsCancellationRequested && ws.State == WebSocketState.Open)
            {
                var r = await EvaluateAsync(Script, ct);
                if (r?["value"] is JsonObject v && v["pos"] is JsonNode pos && v["at"] is JsonNode at && v["now"] is JsonNode now)
                {
                    // The slider shows the position rounded down to its step: half a step on is nearer. Then what has
                    // played since it moved, on NetEase's clock; the moment here is when it arrived.
                    var seconds = pos.GetValue<double>() + (v["step"]?.GetValue<double>() ?? 0) / 2;
                    var behind = Math.Max(0, now.GetValue<double>() - at.GetValue<double>()) / 1000;
                    if (behind < 1.5)
                    {
                        Sample?.Invoke(seconds + behind, DateTimeOffset.UtcNow);
                        Live = true;
                    }
                }
                else if (r?["value"] is JsonObject { } e && e["err"] is not null) Live = false;
                await Task.Delay(250, ct);
            }
        }
        finally
        {
            _socket = null;
            Live = false;
            lock (_waiting)
            {
                foreach (var w in _waiting.Values) w.TrySetResult(null);
                _waiting.Clear();
            }
        }
        await reading;
    }

    private async Task ReadLoopAsync(ClientWebSocket ws, CancellationToken ct)
    {
        var buffer = new byte[64 * 1024];
        using var message = new MemoryStream();
        try
        {
            while (ws.State == WebSocketState.Open && !ct.IsCancellationRequested)
            {
                var r = await ws.ReceiveAsync(buffer, ct);
                if (r.MessageType == WebSocketMessageType.Close) break;
                message.Write(buffer, 0, r.Count);
                if (!r.EndOfMessage) continue;
                if (message.Length > 4 * 1024 * 1024) { message.SetLength(0); continue; }
                var node = JsonNode.Parse(Encoding.UTF8.GetString(message.GetBuffer(), 0, (int)message.Length)) as JsonObject;
                message.SetLength(0);
                if (node?["id"] is JsonNode id && id.GetValueKind() == System.Text.Json.JsonValueKind.Number)
                {
                    TaskCompletionSource<JsonObject?>? w;
                    lock (_waiting) { if (_waiting.Remove(id.GetValue<int>(), out w)) { } }
                    w?.TrySetResult(node["result"]?["result"] as JsonObject);
                }
            }
        }
        catch (Exception e) when (e is WebSocketException or OperationCanceledException or System.Text.Json.JsonException) { }
    }

    private async Task<JsonObject?> EvaluateAsync(string expression, CancellationToken ct)
    {
        if (_socket is not { State: WebSocketState.Open } ws) return null;
        var id = Interlocked.Increment(ref _id);
        var wait = new TaskCompletionSource<JsonObject?>(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (_waiting) _waiting[id] = wait;
        var body = new JsonObject
        {
            ["id"] = id,
            ["method"] = "Runtime.evaluate",
            ["params"] = new JsonObject { ["expression"] = expression, ["returnByValue"] = true },
        };
        var bytes = Encoding.UTF8.GetBytes(body.ToJsonString());
        await _send.WaitAsync(ct);
        try { await ws.SendAsync(bytes, WebSocketMessageType.Text, true, ct); }
        finally { _send.Release(); }
        var done = await Task.WhenAny(wait.Task, Task.Delay(2000, ct));
        if (done != wait.Task)
        {
            lock (_waiting) _waiting.Remove(id);
            return null;
        }
        return await wait.Task;
    }

    public async Task<bool> SeekAsync(double seconds)
    {
        if (!Live || double.IsNaN(seconds)) return false;
        var s = Math.Max(0, seconds).ToString("0.###", System.Globalization.CultureInfo.InvariantCulture);
        var r = await EvaluateAsync($"globalThis.__gsNe2 ? globalThis.__gsNe2.seek({s}) : false", CancellationToken.None);
        return r?["value"]?.GetValueKind() == System.Text.Json.JsonValueKind.True;
    }

    /// <summary>Closes 网易云音乐 and opens it again with a debugging port on the loopback address, so its position and
    /// seek can be followed. Only when the user asks: what it was playing stops.</summary>
    public static async Task<bool> RelaunchAsync()
    {
        string? exe = null;
        var running = Process.GetProcessesByName("cloudmusic");
        foreach (var p in running) exe ??= ImagePath(p);
        if (exe is null || !File.Exists(exe)) { foreach (var p in running) p.Dispose(); return false; }
        foreach (var p in running)
        {
            using (p)
            {
                try { if (!p.HasExited) p.Kill(true); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
            }
        }
        for (var i = 0; i < 50 && Process.GetProcessesByName("cloudmusic") is { Length: > 0 } left; i++)
        {
            foreach (var p in left) p.Dispose();
            await Task.Delay(100);
        }
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        Process.Start(new ProcessStartInfo(exe, $"--remote-debugging-port={port} --remote-debugging-address=127.0.0.1")
        {
            UseShellExecute = false,
            WorkingDirectory = Path.GetDirectoryName(exe) ?? "",
        })?.Dispose();
        return true;
    }

    /// <summary>A song NetEase has in its queue (its play list or 私人漫游), with its id: lyrics and the cover come from
    /// it without a search.</summary>
    public static Song? Queued(string title, string artist)
    {
        var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NetEase", "CloudMusic", "webdata", "file");
        foreach (var name in new[] { "playingList", "fmPlay" })
        {
            try
            {
                var path = Path.Combine(dir, name);
                if (!File.Exists(path)) continue;
                using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                using var reader = new StreamReader(stream, Encoding.UTF8);
                if (JsonNode.Parse(reader.ReadToEnd()) is not { } root) continue;
                if (Find(root, title, artist) is { } song) return song;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Text.Json.JsonException or InvalidOperationException or FormatException) { }
        }
        return null;
    }

    private static Song? Find(JsonNode node, string title, string artist)
    {
        if (node is JsonArray a)
        {
            foreach (var x in a) if (x is not null && Find(x, title, artist) is { } s) return s;
            return null;
        }
        if (node is not JsonObject o) return null;
        if (o["name"] is JsonValue && o["id"] is JsonValue && (o["artists"] is JsonArray || o["ar"] is JsonArray))
        {
            var s = NeteaseApi.ParseSong(o);
            if (Same(s.Title, title) && (artist.Length == 0 || s.Artist.Split(" / ").Any(x => artist.Contains(x, StringComparison.OrdinalIgnoreCase))))
                return s;
            return null;
        }
        foreach (var (_, v) in o) if (v is not null && Find(v, title, artist) is { } s) return s;
        return null;
    }

    private static bool Same(string a, string b) => string.Equals(a.Trim(), b.Trim(), StringComparison.OrdinalIgnoreCase);

    // The command line of another process of this user's (ProcessCommandLineInformation, Windows 8.1 and later).
    [DllImport("ntdll.dll")]
    private static extern int NtQueryInformationProcess(nint process, int cls, nint info, int length, out int returned);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern nint OpenProcess(uint access, bool inherit, int id);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(nint handle);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool QueryFullProcessImageName(nint process, int flags, StringBuilder name, ref int size);

    private const uint QueryLimited = 0x1000;

    private static string? CommandLine(int pid)
    {
        var h = OpenProcess(QueryLimited, false, pid);
        if (h == 0) return null;
        try
        {
            NtQueryInformationProcess(h, 60, 0, 0, out var need);
            if (need <= 0 || need > 1 << 20) return null;
            var buf = Marshal.AllocHGlobal(need);
            try
            {
                if (NtQueryInformationProcess(h, 60, buf, need, out _) != 0) return null;
                var length = Marshal.ReadInt16(buf);
                var text = Marshal.ReadIntPtr(buf, IntPtr.Size);
                return text == 0 ? null : Marshal.PtrToStringUni(text, (ushort)length / 2);
            }
            finally { Marshal.FreeHGlobal(buf); }
        }
        finally { CloseHandle(h); }
    }

    private static string? ImagePath(Process p)
    {
        var h = OpenProcess(QueryLimited, false, p.Id);
        if (h == 0) return null;
        try
        {
            var size = 1024;
            var sb = new StringBuilder(size);
            return QueryFullProcessImageName(h, 0, sb, ref size) ? sb.ToString() : null;
        }
        finally { CloseHandle(h); }
    }

    public void Dispose()
    {
        _run?.Cancel();
        _run = null;
    }
}
