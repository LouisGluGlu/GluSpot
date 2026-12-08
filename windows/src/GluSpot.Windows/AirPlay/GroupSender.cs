using System.Collections.Concurrent;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using GluSpot.Core.Playback;
using Microsoft.Win32.SafeHandles;

namespace GluSpot.Windows.AirPlay;

/// <summary>One run of the native group helper (GluSpotAirPlay.exe <c>--group --pcm-pipe</c>, 6.52's owned-player
/// direct PCM mode): it authenticates every AirPlay receiver, arms one shared RTP/NTP timeline, renders the same
/// PCM to each chosen Windows output delayed to that timeline, and reads our PCM from a private named pipe.
/// Lifecycle: start → connect the pipe (checking the server is our child) → <c>waiting_audio</c> → feed PCM →
/// stop (stdin "stop", then the pipe closes, then a kill after a bounded wait). Any helper error ends the run.</summary>
public sealed class GroupSender : IDisposable
{
    private readonly Process _process;
    private readonly ulong _epoch;
    private readonly BlockingCollection<short[]> _queue = new();
    private readonly CancellationTokenSource _stop = new();
    private readonly TaskCompletionSource _ready = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly Thread _writer;
    private SafeFileHandle? _pipe;
    private long _queuedBytes;
    private int _ended;

    public IReadOnlyList<GroupMember> Members { get; }

    /// <summary>How far the group's sound is behind the PCM fed now: the helper's estimate when valid.</summary>
    public TimeSpan Delay { get; private set; } = TimeSpan.FromMilliseconds(AirPlayGroup.DefaultDelayMs);

    /// <summary>Whether the helper reported <c>streaming</c>: meaningful PCM reached every member's transport
    /// (sender evidence, not proof that anyone hears it).</summary>
    public bool Streaming { get; private set; }

    /// <summary>The helper's last error, as it wrote it (English, for the log).</summary>
    public string? LastError { get; private set; }

    /// <summary>Raised once when the helper ends for any reason other than <see cref="Dispose"/>.</summary>
    public event EventHandler<string?>? Ended;

    /// <summary>Raised when <see cref="Streaming"/> or <see cref="Delay"/> changes.</summary>
    public event EventHandler? Changed;

    private GroupSender(Process process, ulong epoch, IReadOnlyList<GroupMember> members)
    {
        _process = process;
        _epoch = epoch;
        Members = members;
        _writer = new Thread(WritePcm) { IsBackground = true, Name = "GluSpot group PCM" };
    }

    /// <summary>The helper beside the app (<c>native\GluSpotAirPlay.exe</c>), or in a development checkout's
    /// <c>build\native-airplay</c>; null when neither is there.</summary>
    public static string? FindHelper()
    {
        var baseDir = AppContext.BaseDirectory;
        foreach (var candidate in new[] { Path.Combine(baseDir, "native", "GluSpotAirPlay.exe"), Path.Combine(baseDir, "GluSpotAirPlay.exe") })
            if (File.Exists(candidate)) return candidate;
        for (var dir = new DirectoryInfo(baseDir); dir is not null; dir = dir.Parent)
        {
            var built = Path.Combine(dir.FullName, "build", "native-airplay", "GluSpotAirPlay.exe");
            if (File.Exists(built)) return built;
        }
        return null;
    }

    /// <summary>Starts the helper and connects its pipe. Throws with a Chinese message when it cannot.</summary>
    public static async Task<GroupSender> StartAsync(string helper, string sourceId, IReadOnlyList<GroupMember> members,
        IReadOnlyDictionary<string, int> offsets, CancellationToken cancel)
    {
        var epoch = AirPlayGroup.NewEpoch();
        var pipe = AirPlayGroup.NewPipeName();
        var self = Process.GetCurrentProcess();
        var args = AirPlayGroup.HelperArguments(pipe, (uint)Environment.ProcessId, CreationTime(self.SafeHandle), epoch, sourceId, members);
        var info = new ProcessStartInfo(helper)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = System.Text.Encoding.UTF8,
            StandardErrorEncoding = System.Text.Encoding.UTF8,
        };
        foreach (var a in args) info.ArgumentList.Add(a);
        var process = Process.Start(info) ?? throw new InvalidOperationException("无法启动合唱助手");
        var sender = new GroupSender(process, epoch, members);
        Log.Write($"start epoch={epoch} helper={helper} members=" + string.Join(" | ", members.Select(m => $"{m.Name} [{m.WindowsEndpoint ?? m.Receiver?.Host}]")));
        sender.StartReaders();
        // Calibrations go in before the group arms, so each output starts in place.
        foreach (var m in members)
            if (m.WindowsEndpoint is { } ep && offsets.TryGetValue(ep, out var ms) && ms != 0) sender.SetLocalOffset(ep, ms);
        try
        {
            sender._pipe = await Task.Run(() => sender.ConnectPipe(pipe, cancel), cancel);
            sender._writer.Start();
            return sender;
        }
        catch
        {
            sender.Dispose();
            throw;
        }
    }

    /// <summary>Completes when the helper has authenticated every receiver and armed the timeline
    /// (<c>waiting_audio</c>); faults if it ends first. Bounded by the helper's own 20 s connect limit.</summary>
    public Task Ready => _ready.Task;

    /// <summary>Queues one chunk of 44.1 kHz stereo PCM16. False once the run ended or the bounded queue is full
    /// (the helper stopped taking audio): the group must stop then rather than grow.</summary>
    public bool Submit(short[] pcm)
    {
        if (_ended != 0 || pcm.Length == 0 || pcm.Length % 2 != 0) return false;
        var bytes = pcm.Length * 2;
        if (Interlocked.Add(ref _queuedBytes, bytes) > AirPlayGroup.MaxQueuedBytes)
        {
            Interlocked.Add(ref _queuedBytes, -bytes);
            End("PCM queue full");
            return false;
        }
        try { _queue.Add(pcm); }
        catch (InvalidOperationException) { return false; }
        return true;
    }

    private void StartReaders()
    {
        var stdout = new Thread(() =>
        {
            try
            {
                while (_process.StandardOutput.ReadLine() is { } line)
                    if (AirPlayGroup.ParseEvent(line) is { } ev)
                    {
                        Log.Event(ev.Event, line);
                        OnEvent(ev);
                    }
            }
            catch (Exception) { }
            End(LastError ?? "helper exited");
        }) { IsBackground = true, Name = "GluSpot group status" };
        stdout.Start();
        // stderr carries the upstream sender's diagnostics; it must be drained so the helper never blocks on it.
        var stderr = new Thread(() =>
        {
            try { while (_process.StandardError.ReadLine() is not null) { } }
            catch (Exception) { }
        }) { IsBackground = true, Name = "GluSpot group log" };
        stderr.Start();
    }

    private void OnEvent(HelperEvent ev)
    {
        if (ev.Epoch is { } e && e != _epoch) return;
        switch (ev.Event)
        {
            case "waiting_audio":
                _ready.TrySetResult();
                break;
            case "streaming":
                _ready.TrySetResult();
                Streaming = true;
                Changed?.Invoke(this, EventArgs.Empty);
                break;
            case "stats" when ev.TimingValid && ev.EstimatedDelayMs is { } ms && ms is > 0 and < 10_000:
                var next = TimeSpan.FromMilliseconds(ms);
                // Small wobble of the input queue is not worth moving the lyrics for.
                if (Math.Abs((next - Delay).TotalMilliseconds) > 40)
                {
                    Delay = next;
                    Changed?.Invoke(this, EventArgs.Empty);
                }
                break;
            case "error":
                LastError = ev.Message;
                break;
            case "stopped":
                End(LastError);
                break;
        }
    }

    /// <summary>Shifts one local Windows output against the group (positive later), live. False once the run ended.</summary>
    public bool SetLocalOffset(string endpoint, int ms)
    {
        if (_ended != 0) return false;
        try
        {
            lock (_process)
            {
                _process.StandardInput.WriteLine(AirPlayGroup.OffsetCommand(endpoint, ms));
                _process.StandardInput.Flush();
            }
            Log.Write($"offset {endpoint} {ms} ms");
            return true;
        }
        catch (Exception) { return false; }
    }

    private void End(string? why)
    {
        if (Interlocked.Exchange(ref _ended, 1) != 0) return;
        Log.Write("ended: " + (why ?? "(no reason)"));
        _ready.TrySetException(new InvalidOperationException(AirPlayGroup.Explain(why)));
        _queue.CompleteAdding();
        if (!_stop.IsCancellationRequested) Ended?.Invoke(this, why);
    }

    private SafeFileHandle ConnectPipe(string name, CancellationToken cancel)
    {
        var deadline = Stopwatch.StartNew();
        while (deadline.Elapsed < TimeSpan.FromSeconds(5))
        {
            cancel.ThrowIfCancellationRequested();
            if (_process.HasExited) break;
            var handle = CreateFileW(@"\\.\pipe\" + name, GenericWrite, 0, IntPtr.Zero, OpenExisting, 0, IntPtr.Zero);
            if (!handle.IsInvalid)
            {
                // The pipe name is random, but only our own child may be on the other end.
                if (GetNamedPipeServerProcessId(handle, out var server) && server == (uint)_process.Id && !_process.HasExited)
                    return handle;
                handle.Dispose();
                throw new InvalidOperationException("合唱助手身份不符");
            }
            handle.Dispose();
            Thread.Sleep(25);
        }
        throw new InvalidOperationException(LastError is { } e ? AirPlayGroup.Explain(e) : "合唱助手没有响应");
    }

    private void WritePcm()
    {
        var header = new byte[24];
        ulong sequence = 0;
        try
        {
            using var stream = new FileStream(_pipe!, FileAccess.Write, 0, false);
            foreach (var pcm in _queue.GetConsumingEnumerable(_stop.Token))
            {
                Interlocked.Add(ref _queuedBytes, -pcm.Length * 2);
                for (var offset = 0; offset < pcm.Length; offset += AirPlayGroup.MaxPacketFrames * 2)
                {
                    var count = Math.Min(pcm.Length - offset, AirPlayGroup.MaxPacketFrames * 2);
                    AirPlayGroup.WriteHeader(header, _epoch, ++sequence, count / 2);
                    stream.Write(header);
                    stream.Write(MemoryMarshal.AsBytes(pcm.AsSpan(offset, count)));
                }
                stream.Flush();
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { End("PCM pipe: " + e.Message); }
    }

    public void Dispose()
    {
        _stop.Cancel();
        Interlocked.Exchange(ref _ended, 1);
        _ready.TrySetCanceled();
        try { _queue.CompleteAdding(); } catch (ObjectDisposedException) { }
        try
        {
            Log.Write("stop requested");
            if (!_process.HasExited)
                lock (_process)
                {
                    _process.StandardInput.WriteLine("stop");
                    _process.StandardInput.Flush();
                }
        }
        catch (Exception) { }
        // A writer blocked in WriteFile (the helper not reading) is released by cancelling its I/O.
        if (_pipe is { IsInvalid: false } pipe) CancelIoEx(pipe, IntPtr.Zero);
        if (_writer.IsAlive) _writer.Join(500);
        _pipe?.Dispose();
        try
        {
            // The helper bounds its own TEARDOWN to 800 ms per receiver; past this it is stuck.
            if (!_process.WaitForExit(4000)) _process.Kill(entireProcessTree: true);
        }
        catch (Exception) { }
        _process.Dispose();
    }

    /// <summary>%LOCALAPPDATA%\GluSpot\group.log: the helper's events as it wrote them, its stats every 5 s, and
    /// starts, offsets and stops, so a report of “不同步” comes with each output's timing. At most 2 MB, then rotated.</summary>
    public static class Log
    {
        public static string FilePath { get; } = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GluSpot", "group.log");
        private static readonly object Gate = new();
        private static long _lastStats;

        public static void Event(string name, string line)
        {
            if (name == "stats")
            {
                var now = Environment.TickCount64;
                if (now - Interlocked.Read(ref _lastStats) < 5000) return;
                Interlocked.Exchange(ref _lastStats, now);
            }
            Write(line);
        }

        public static void Write(string text)
        {
            try
            {
                lock (Gate)
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
                    if (File.Exists(FilePath) && new FileInfo(FilePath).Length > 2_000_000)
                        File.Move(FilePath, FilePath + ".1", overwrite: true);
                    File.AppendAllText(FilePath, $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff}] {text}{Environment.NewLine}");
                }
            }
            catch (Exception) { }
        }
    }

    /// <summary>This process's creation time as the 100 ns FILETIME the helper compares against.</summary>
    private static ulong CreationTime(SafeHandle process)
    {
        if (!GetProcessTimes(process, out var created, out _, out _, out _)) throw new Win32Exception();
        return (ulong)created;
    }

    private const uint GenericWrite = 0x40000000;
    private const uint OpenExisting = 3;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetNamedPipeServerProcessId(SafeFileHandle pipe, out uint processId);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CancelIoEx(SafeFileHandle handle, IntPtr overlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetProcessTimes(SafeHandle process, out long creation, out long exit, out long kernel, out long user);
}
