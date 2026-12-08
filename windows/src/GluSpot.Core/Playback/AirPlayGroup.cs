using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace GluSpot.Core.Playback;

/// <summary>An AirPlay receiver found on the network (a HomePod, an AirPlay speaker, an Apple TV).
/// <see cref="Id"/> is stable across runs: <c>airplay:</c> plus the advertised device ID.</summary>
public sealed record AirPlayReceiver(string Id, string Name, string Kind, string Host, int Port, string DeviceId, bool Restricted);

/// <summary>One output in a synchronized group: a Windows render endpoint or an AirPlay receiver.</summary>
public sealed record GroupMember(string Id, string Name, string? WindowsEndpoint, AirPlayReceiver? Receiver)
{
    public static GroupMember Windows(string endpoint, string name) => new("windows:" + endpoint, name, endpoint, null);
    public static GroupMember AirPlay(AirPlayReceiver receiver) => new(receiver.Id, receiver.Name, null, receiver);
}

/// <summary>The pure parts of 多设备合唱 (docs/windows-airplay-group.md): reading DNS-SD adverts, the native
/// helper's command line and events, the PCM pipe's packet header, and the PCM conversion before the pipe.
/// The helper itself is native/airplay_sender's <c>--group --pcm-pipe</c> mode, unchanged from 6.52.</summary>
public static class AirPlayGroup
{
    public const int SampleRate = 44100;
    /// <summary>The helper's limits: at most eight outputs, at most 16384 frames a packet.</summary>
    public const int MaxMembers = 8;
    public const int MaxPacketFrames = 16384;
    /// <summary>Audio waiting for the pipe is bounded to four seconds (705600 bytes), as in 6.52's
    /// OwnedPcmProcess; past it the group stops rather than grow.</summary>
    public const int MaxQueuedBytes = SampleRate * 4 * 4;
    /// <summary>Until the helper reports a valid estimate, the group's sound is assumed this far behind the
    /// decoder (the helper's 1.75 s local reserve or 1.5 s RTP offset plus its input queue).</summary>
    public const int DefaultDelayMs = 2000;

    public const string AirPlayService = "_airplay._tcp";
    public const string RaopService = "_raop._tcp";

    /// <summary>A receiver from one DNS-SD advert, or null when it has no usable IPv4 address or port.
    /// HomePods advertise both services; <see cref="Merge"/> keeps the <c>_airplay</c> one.</summary>
    public static AirPlayReceiver? FromService(string instanceName, string service, IEnumerable<string> addresses,
        int port, IEnumerable<string> txt)
    {
        if (port is < 1 or > 65535) return null;
        var usable = addresses.Select(a => IPAddress.TryParse(a, out var ip) ? ip : null)
            .Where(ip => ip is not null && UsableIpv4(ip)).Select(ip => ip!).ToList();
        if (usable.Count == 0) return null;
        // Multi-interface receivers can advertise a link-local address first: prefer the normal LAN one.
        var host = usable.OrderBy(ip => IsLinkLocal(ip) ? 1 : 0).First().ToString();
        var props = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var entry in txt)
        {
            var eq = entry.IndexOf('=');
            var key = eq < 0 ? entry : entry[..eq];
            if (key.Length > 0) props.TryAdd(key, eq < 0 ? "" : entry[(eq + 1)..]);
        }
        var label = instanceName;
        var raopId = "";
        if (service.StartsWith(RaopService, StringComparison.OrdinalIgnoreCase) && label.IndexOf('@') is var at and > 0)
        {
            raopId = label[..at];
            label = label[(at + 1)..];
        }
        var deviceId = (props.GetValueOrDefault("deviceid") ?? raopId).Replace(":", "").Replace("-", "").ToUpperInvariant();
        var model = (props.GetValueOrDefault("model") ?? props.GetValueOrDefault("am") ?? "").Trim();
        var key2 = model.ToLowerInvariant();
        var kind = key2 is "audioaccessory5,1" or "homepod mini" ? "homepod-mini"
            : key2.Contains("homepod") || key2.StartsWith("audioaccessory") ? "homepod" : "airplay";
        // act=2: HomeKit access limited to the owner ("Allow AirPlay for: Current User"); HomePods omit it.
        var restricted = props.GetValueOrDefault("act")?.Trim() == "2";
        var name = label.Trim();
        if (name.Length > 160) name = name[..160];
        return new AirPlayReceiver("airplay:" + (deviceId.Length > 0 ? deviceId : host), name.Length > 0 ? name : "AirPlay",
            kind, host, port, deviceId, restricted);
    }

    /// <summary>One receiver per device, the <c>_airplay</c> advert winning over <c>_raop</c>, sorted by name.</summary>
    public static IReadOnlyList<AirPlayReceiver> Merge(IEnumerable<(string Service, AirPlayReceiver Receiver)> found)
    {
        var merged = new Dictionary<string, AirPlayReceiver>();
        foreach (var (_, r) in found.OrderBy(f => f.Service.StartsWith(AirPlayService, StringComparison.OrdinalIgnoreCase) ? 1 : 0))
            merged[r.Id] = r;
        return merged.Values.OrderBy(r => r.Name, StringComparer.CurrentCultureIgnoreCase).ThenBy(r => r.Id, StringComparer.Ordinal).ToList();
    }

    private static bool UsableIpv4(IPAddress ip)
    {
        if (ip.AddressFamily != AddressFamily.InterNetwork) return false;
        var b = ip.GetAddressBytes();
        return !(b[0] == 0 || b[0] == 127 || b[0] >= 224);
    }

    private static bool IsLinkLocal(IPAddress ip) => ip.GetAddressBytes() is [169, 254, ..];

    private static readonly Regex EndpointPattern = new(@"\{0\.0\.[01]\.00000000\}\.\{[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}", RegexOptions.CultureInvariant);

    /// <summary>The Core Audio endpoint ID (<c>{0.0.0.00000000}.{guid}</c>) inside a Windows.Devices.Enumeration
    /// audio device ID (<c>\\?\SWD#MMDEVAPI#{0.0.0.00000000}.{guid}#{interface}</c>), or null.</summary>
    public static string? EndpointFromDeviceId(string deviceId)
    {
        var m = EndpointPattern.Match(deviceId ?? "");
        return m.Success ? m.Value : null;
    }

    public static bool IsPipeName(string name) => Regex.IsMatch(name, "^GluSpotPCM-[0-9a-f]{32}$");

    /// <summary>A fresh pipe name: <c>GluSpotPCM-</c> plus 32 random lowercase hex digits, as the helper requires.</summary>
    public static string NewPipeName() => "GluSpotPCM-" + Convert.ToHexStringLower(System.Security.Cryptography.RandomNumberGenerator.GetBytes(16));

    /// <summary>A positive random epoch; each started group gets its own.</summary>
    public static ulong NewEpoch()
    {
        ulong e;
        do e = BinaryPrimitives.ReadUInt64LittleEndian(System.Security.Cryptography.RandomNumberGenerator.GetBytes(8)) >> 1;
        while (e == 0);
        return e;
    }

    /// <summary>A MAC-like sender identity for this installation (locally administered, unicast).</summary>
    public static string NewSourceId()
    {
        var b = System.Security.Cryptography.RandomNumberGenerator.GetBytes(6);
        b[0] = (byte)((b[0] | 0x02) & 0xFE);
        return string.Join(':', b.Select(x => x.ToString("X2")));
    }

    public static bool IsSourceId(string? id) => id is not null && Regex.IsMatch(id, "^(?:[0-9A-F]{2}:){5}[0-9A-F]{2}$");

    /// <summary>Whether <paramref name="members"/> can be a group: two to eight distinct outputs, every receiver
    /// with a usable IPv4 address, at most one entry per endpoint or address. Null when fine, else why (Chinese).</summary>
    public static string? Validate(IReadOnlyList<GroupMember> members)
    {
        if (members.Count < 2) return "至少选择两个输出设备";
        if (members.Count > MaxMembers) return $"最多同时使用 {MaxMembers} 个输出设备";
        var ids = new HashSet<string>(StringComparer.Ordinal);
        var targets = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var m in members)
        {
            if (!ids.Add(m.Id)) return "设备重复";
            if (m.WindowsEndpoint is { } ep)
            {
                if (EndpointPattern.Match(ep) is not { Success: true } match || match.Value != ep || !targets.Add(ep)) return "本机输出无效或重复";
            }
            else if (m.Receiver is { } r)
            {
                if (!IPAddress.TryParse(r.Host, out var ip) || !UsableIpv4(ip) || r.Port is < 1 or > 65535 || !targets.Add(r.Host + ":" + r.Port))
                    return $"“{r.Name}”的地址无效或重复";
                if (r.Restricted) return $"“{r.Name}”只允许它的主人投放";
            }
            else return "设备无效";
        }
        return null;
    }

    /// <summary>The helper's command line (after the executable) for direct PCM from this app.</summary>
    public static List<string> HelperArguments(string pipe, uint parentPid, ulong parentCreatedAt, ulong epoch,
        string sourceId, IReadOnlyList<GroupMember> members)
    {
        if (!IsPipeName(pipe)) throw new ArgumentException("pipe name", nameof(pipe));
        if (parentPid == 0 || parentCreatedAt == 0 || epoch == 0) throw new ArgumentException("parent identity or epoch");
        if (!IsSourceId(sourceId)) throw new ArgumentException("source id", nameof(sourceId));
        if (Validate(members) is { } why) throw new ArgumentException(why, nameof(members));
        var args = new List<string> { "--group", "--pcm-pipe", pipe, "--pcm-parent-pid", parentPid.ToString(),
            "--pcm-parent-created-at", parentCreatedAt.ToString(), "--pcm-epoch", epoch.ToString(), "--source-id", sourceId };
        foreach (var m in members.Where(m => m.WindowsEndpoint is not null))
            args.AddRange(["--local-endpoint", m.WindowsEndpoint!]);
        foreach (var r in members.Select(m => m.Receiver).OfType<AirPlayReceiver>())
            args.AddRange(["--receiver-id", r.Id, "--host", r.Host, "--port", r.Port.ToString(),
                "--device-id", r.DeviceId.Length > 0 ? r.DeviceId : r.Host, "--name", Clean(r.Name)]);
        return args;
    }

    // The helper rejects control characters in names.
    private static string Clean(string s) => new(s.Select(c => c < 32 || c == 127 ? ' ' : c).ToArray());

    /// <summary>The 24-byte little-endian packet header: <c>GPCM</c>, epoch, sequence (from 1), frame count.</summary>
    public static void WriteHeader(Span<byte> into, ulong epoch, ulong sequence, int frames)
    {
        if (into.Length < 24) throw new ArgumentException("header needs 24 bytes");
        if (frames is < 1 or > MaxPacketFrames) throw new ArgumentOutOfRangeException(nameof(frames));
        "GPCM"u8.CopyTo(into);
        BinaryPrimitives.WriteUInt64LittleEndian(into[4..], epoch);
        BinaryPrimitives.WriteUInt64LittleEndian(into[12..], sequence);
        BinaryPrimitives.WriteUInt32LittleEndian(into[20..], (uint)frames);
    }

    /// <summary>Interleaved float samples (any channel count) to stereo PCM16: mono is doubled, more than two
    /// channels keep the first two. Returns the frames written.</summary>
    public static int ToStereoPcm16(ReadOnlySpan<float> samples, int channels, Span<short> into)
    {
        if (channels < 1) return 0;
        var frames = Math.Min(samples.Length / channels, into.Length / 2);
        for (var i = 0; i < frames; i++)
        {
            var l = samples[i * channels];
            var r = channels > 1 ? samples[i * channels + 1] : l;
            into[2 * i] = Pcm16(l);
            into[2 * i + 1] = Pcm16(r);
        }
        return frames;
    }

    private static short Pcm16(float v)
    {
        if (float.IsNaN(v)) return 0;
        var s = MathF.Round(Math.Clamp(v, -1f, 1f) * 32767f);
        return (short)s;
    }

    /// <summary>One line the helper wrote on stdout (newline-delimited JSON), or null for anything unreadable.</summary>
    public static HelperEvent? ParseEvent(string? line)
    {
        if (string.IsNullOrWhiteSpace(line)) return null;
        try
        {
            using var doc = JsonDocument.Parse(line);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("event", out var ev) || ev.ValueKind != JsonValueKind.String) return null;
            string? message = root.TryGetProperty("message", out var m) && m.ValueKind == JsonValueKind.String ? m.GetString() : null;
            double? delay = null;
            var valid = false;
            ulong? epoch = null;
            int airplay = 0, members = 0;
            if (root.TryGetProperty("timing", out var t) && t.ValueKind == JsonValueKind.Object)
            {
                valid = t.TryGetProperty("valid", out var v) && v.ValueKind == JsonValueKind.True;
                if (t.TryGetProperty("estimated_delay_ms", out var d) && d.ValueKind == JsonValueKind.Number) delay = d.GetDouble();
            }
            if (root.TryGetProperty("pcm_epoch", out var pe) && pe.TryGetUInt64(out var e1)) epoch = e1;
            if (root.TryGetProperty("group", out var g) && g.ValueKind == JsonValueKind.Object)
            {
                if (g.TryGetProperty("pcm_epoch", out var ge) && ge.TryGetUInt64(out var e2)) epoch = e2;
                if (g.TryGetProperty("airplay_members", out var a) && a.TryGetInt32(out var ai)) airplay = ai;
                if (g.TryGetProperty("members", out var n) && n.TryGetInt32(out var ni)) members = ni;
            }
            return new HelperEvent(ev.GetString()!, message, delay, valid, epoch, members, airplay);
        }
        catch (JsonException) { return null; }
    }

    /// <summary>The helper's calibration bound for one Windows output, and the UI's (finer, within it).</summary>
    public const int MaxOffsetMs = 1000;
    public const int UiOffsetMs = 500;

    /// <summary>The stdin line that shifts one local output by <paramref name="ms"/> (positive later).</summary>
    public static string OffsetCommand(string endpoint, int ms) =>
        "{\"command\":\"set_local_offset\",\"endpoint_hex\":\"" + Convert.ToHexStringLower(System.Text.Encoding.UTF8.GetBytes(endpoint))
        + "\",\"offset_ms\":" + Math.Clamp(ms, -MaxOffsetMs, MaxOffsetMs).ToString(System.Globalization.CultureInfo.InvariantCulture) + "}";

    /// <summary>Stored calibrations: <c>endpoint=ms</c> lines. Unreadable lines are skipped, values clamped.</summary>
    public static Dictionary<string, int> ParseOffsets(string? stored)
    {
        var result = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in (stored ?? "").Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            var eq = line.LastIndexOf('=');
            if (eq <= 0 || EndpointFromDeviceId(line[..eq]) != line[..eq]) continue;
            if (int.TryParse(line[(eq + 1)..], System.Globalization.NumberStyles.AllowLeadingSign, System.Globalization.CultureInfo.InvariantCulture, out var ms) && ms != 0)
                result[line[..eq]] = Math.Clamp(ms, -MaxOffsetMs, MaxOffsetMs);
        }
        return result;
    }

    public static string FormatOffsets(IReadOnlyDictionary<string, int> offsets) =>
        string.Join('\n', offsets.Where(o => o.Value != 0).OrderBy(o => o.Key, StringComparer.Ordinal)
            .Select(o => o.Key + "=" + o.Value.ToString(System.Globalization.CultureInfo.InvariantCulture)));

    /// <summary>The calibration in words: “准时”, “提前 120 毫秒”, “推迟 40 毫秒”.</summary>
    public static string OffsetText(int ms) => ms == 0 ? "准时" : ms < 0 ? $"提前 {-ms} 毫秒" : $"推迟 {ms} 毫秒";

    /// <summary>A helper error message in words for the user.</summary>
    public static string Explain(string? message)
    {
        var m = message ?? "";
        if (m.Contains("timed out", StringComparison.OrdinalIgnoreCase))
            return "连接 AirPlay 设备超时：请确认设备允许投放，并允许 GluSpotAirPlay 接收入站 UDP（Windows 防火墙）";
        if (m.Contains("PIN", StringComparison.Ordinal) || m.Contains("interactive pairing", StringComparison.OrdinalIgnoreCase))
            return "这台设备需要配对码，暂不支持";
        if (m.Contains("Receiver ended", StringComparison.OrdinalIgnoreCase)) return "AirPlay 设备结束了合唱";
        if (m.Contains("Local renderer", StringComparison.OrdinalIgnoreCase) || m.Contains("endpoint", StringComparison.OrdinalIgnoreCase))
            return "本机输出设备无法使用";
        if (m.Contains("Direct PCM", StringComparison.OrdinalIgnoreCase)) return "播放器音频中断";
        return "合唱出错，已停止";
    }
}

/// <summary>One helper event: its name, message, and from <c>stats</c> the timing estimate and group size.</summary>
public sealed record HelperEvent(string Event, string? Message, double? EstimatedDelayMs, bool TimingValid,
    ulong? Epoch, int Members, int AirPlayMembers);

/// <summary>Linear resampling of interleaved stereo PCM16 to 44.1 kHz, keeping its phase across calls. The
/// helper corrects the remaining clock drift; this only changes the nominal rate (an AudioGraph at 48 kHz).</summary>
public sealed class StereoResampler
{
    private readonly double _step;
    private double _pos;
    private short _lastL, _lastR;
    private bool _primed;

    public StereoResampler(int fromRate, int toRate = AirPlayGroup.SampleRate)
    {
        if (fromRate <= 0 || toRate <= 0) throw new ArgumentOutOfRangeException(nameof(fromRate));
        _step = (double)fromRate / toRate;
        Passthrough = fromRate == toRate;
    }

    public bool Passthrough { get; }

    /// <summary>Resamples <paramref name="frames"/> stereo frames of <paramref name="input"/>; returns the output.</summary>
    public short[] Process(ReadOnlySpan<short> input, int frames)
    {
        if (Passthrough) return input[..(frames * 2)].ToArray();
        if (frames <= 0) return [];
        var output = new List<short>((int)(frames / _step) * 2 + 4);
        // Position is measured with index -1 being the last frame of the previous call.
        if (!_primed) { _lastL = input[0]; _lastR = input[1]; _primed = true; _pos = 0; }
        while (true)
        {
            var i = (int)Math.Floor(_pos);
            var j = i + 1;
            if (j >= frames) break;
            var f = _pos - i;
            short l0, r0;
            if (i < 0) { l0 = _lastL; r0 = _lastR; } else { l0 = input[2 * i]; r0 = input[2 * i + 1]; }
            short l1 = input[2 * j], r1 = input[2 * j + 1];
            output.Add((short)Math.Round(l0 + (l1 - l0) * f));
            output.Add((short)Math.Round(r0 + (r1 - r0) * f));
            _pos += _step;
        }
        _pos -= frames;
        _lastL = input[2 * (frames - 1)];
        _lastR = input[2 * (frames - 1) + 1];
        return output.ToArray();
    }
}
