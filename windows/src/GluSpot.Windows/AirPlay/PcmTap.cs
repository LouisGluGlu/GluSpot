using System.Runtime.InteropServices;
using GluSpot.Core.Playback;
using global::Windows.Media;
using global::Windows.Media.Audio;
using global::Windows.Media.Core;
using global::Windows.Media.MediaProperties;
using global::Windows.Media.Render;

namespace GluSpot.Windows.AirPlay;

/// <summary>The PCM source of 多设备合唱. MediaPlayer gives no samples, so a second decoder, an AudioGraph with a
/// media-source input and a frame output (no device output: nothing here is heard), decodes the same stream and
/// hands each 10 ms quantum to <c>sink</c> as 44.1 kHz stereo PCM16. A graph with no device output free-runs
/// (measured: about 1000× real time), so an unconnected device output node paces it: it renders only silence on
/// the default output, and the graph runs on that device's clock and keeps running while nothing plays, so the helper's timeline never stops; between songs
/// and while paused it delivers silence. The native helper corrects the remaining clock drift.</summary>
public sealed class PcmTap : IDisposable
{
    private readonly AudioGraph _graph;
    private readonly AudioFrameOutputNode _output;
    private AudioDeviceOutputNode? _pace;
    private readonly Action<short[]> _sink;
    private readonly StereoResampler _resampler;
    private readonly int _channels;
    private readonly object _gate = new();
    private MediaSourceAudioInputNode? _input;
    private int _sourceVersion;
    private float[] _floats = [];
    private short[] _pcm = [];
    private bool _disposed;

    private PcmTap(AudioGraph graph, Action<short[]> sink)
    {
        _graph = graph;
        _sink = sink;
        _output = graph.CreateFrameOutputNode();
        var format = graph.EncodingProperties;
        _channels = (int)Math.Max(1, format.ChannelCount);
        _resampler = new StereoResampler((int)format.SampleRate);
        _graph.QuantumStarted += OnQuantum;
        _graph.UnrecoverableErrorOccurred += (_, e) => Failed?.Invoke(this, $"AudioGraph {e.Error}");
    }

    /// <summary>Raised (on an audio thread) when the graph can no longer run.</summary>
    public event EventHandler<string>? Failed;

    /// <summary>The decoder's position in the current song, or null with no song loaded.</summary>
    public TimeSpan? Position
    {
        get { lock (_gate) return _input?.Position; }
    }

    public static async Task<PcmTap> CreateAsync(Action<short[]> sink)
    {
        // Ask for the helper's own format; a graph that will not take it runs at the device rate and is resampled.
        var wanted = new AudioGraphSettings(AudioRenderCategory.Media) { QuantumSizeSelectionMode = QuantumSizeSelectionMode.SystemDefault };
        var props = AudioEncodingProperties.CreatePcm(AirPlayGroup.SampleRate, 2, 32);
        props.Subtype = MediaEncodingSubtypes.Float;
        wanted.EncodingProperties = props;
        var created = await AudioGraph.CreateAsync(wanted);
        if (created.Status != AudioGraphCreationStatus.Success)
            created = await AudioGraph.CreateAsync(new AudioGraphSettings(AudioRenderCategory.Media));
        if (created.Status != AudioGraphCreationStatus.Success)
            throw new InvalidOperationException($"AudioGraph {created.Status}");
        var tap = new PcmTap(created.Graph, sink);
        var pace = await tap._graph.CreateDeviceOutputNodeAsync();
        if (pace.Status != AudioDeviceNodeCreationStatus.Success)
        {
            tap.Dispose();
            throw new InvalidOperationException($"AudioDeviceOutputNode {pace.Status}");
        }
        // Nothing is connected to it: it only sets the pace.
        tap._pace = pace.DeviceOutputNode;
        tap._graph.Start();
        return tap;
    }

    /// <summary>Loads <paramref name="url"/>, seeks to <paramref name="at"/> and starts it if <paramref name="play"/>.
    /// The previous song stops at once; until the new one opens the tap delivers silence.</summary>
    public async Task SetSourceAsync(Uri url, TimeSpan at, bool play)
    {
        int version;
        lock (_gate)
        {
            if (_disposed) return;
            version = ++_sourceVersion;
            DropInput();
        }
        var result = await _graph.CreateMediaSourceAudioInputNodeAsync(MediaSource.CreateFromUri(url));
        if (result.Status != MediaSourceAudioInputNodeCreationStatus.Success)
            throw new InvalidOperationException($"MediaSourceAudioInputNode {result.Status}");
        var node = result.Node;
        lock (_gate)
        {
            if (_disposed || version != _sourceVersion) { node.Dispose(); return; }
            _input = node;
            node.AddOutgoingConnection(_output);
            if (at > TimeSpan.Zero) node.Seek(at);
            if (play) node.Start(); else node.Stop();
        }
    }

    /// <summary>Follows the player: play from <paramref name="at"/>, or hold.</summary>
    public void Follow(bool playing, TimeSpan at)
    {
        lock (_gate)
        {
            if (_input is not { } node) return;
            node.Seek(at);
            if (playing) node.Start(); else node.Stop();
        }
    }

    public void Seek(TimeSpan at)
    {
        lock (_gate) _input?.Seek(at);
    }

    /// <summary>Drops the song (between songs, or when the player has nothing): the tap delivers silence.</summary>
    public void Clear()
    {
        lock (_gate)
        {
            _sourceVersion++;
            DropInput();
        }
    }

    private void DropInput()
    {
        if (_input is not { } old) return;
        _input = null;
        try
        {
            old.Stop();
            old.RemoveOutgoingConnection(_output);
        }
        catch (Exception) { }
        old.Dispose();
    }

    private unsafe void OnQuantum(AudioGraph sender, object args)
    {
        short[] chunk;
        try
        {
            using var frame = _output.GetFrame();
            using var buffer = frame.LockBuffer(AudioBufferAccessMode.Read);
            using var reference = buffer.CreateReference();
            var bytes = (int)buffer.Length;
            if (bytes < sizeof(float) * _channels) return;
            var count = bytes / sizeof(float);
            if (_floats.Length < count) _floats = new float[count];
            if (!CopyBytes(reference, _floats.AsSpan(0, count))) return;
            var frames = count / _channels;
            if (_pcm.Length < frames * 2) _pcm = new short[frames * 2];
            var written = AirPlayGroup.ToStereoPcm16(_floats.AsSpan(0, count), _channels, _pcm);
            chunk = _resampler.Process(_pcm, written);
        }
        catch (Exception e)
        {
            Failed?.Invoke(this, e.Message);
            return;
        }
        if (chunk.Length > 0) _sink(chunk);
    }

    private static readonly Guid ByteAccess = new("5B0D3235-4DBA-4D44-865E-8F1D0E4FD04D");

    /// <summary>Reads an IMemoryBufferReference through IMemoryBufferByteAccess::GetBuffer.</summary>
    private static unsafe bool CopyBytes(global::Windows.Foundation.IMemoryBufferReference reference, Span<float> into)
    {
        var unknown = WinRT.MarshalInspectable<object>.FromManaged(reference);
        try
        {
            var iid = ByteAccess;
            if (Marshal.QueryInterface(unknown, in iid, out var access) != 0 || access == IntPtr.Zero) return false;
            try
            {
                byte* data;
                uint capacity;
                var getBuffer = (delegate* unmanaged[Stdcall]<IntPtr, byte**, uint*, int>)(*(*(void***)access + 3));
                if (getBuffer(access, &data, &capacity) != 0 || data == null) return false;
                var have = (int)Math.Min(capacity / sizeof(float), (uint)into.Length);
                new ReadOnlySpan<float>(data, have).CopyTo(into);
                return have == into.Length;
            }
            finally { Marshal.Release(access); }
        }
        finally { Marshal.Release(unknown); }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_disposed) return;
            _disposed = true;
            DropInput();
        }
        _graph.QuantumStarted -= OnQuantum;
        try { _graph.Stop(); }
        catch (Exception) { }
        _output.Dispose();
        _pace?.Dispose();
        _graph.Dispose();
    }
}
