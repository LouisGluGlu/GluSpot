using GluSpot.Core.Playback;

namespace GluSpot.Core.Tests;

public class AirPlayGroupTests
{
    private const string Endpoint = "{0.0.0.00000000}.{5c6a8e0b-1111-4a2b-9c3d-0123456789ab}";

    private static AirPlayReceiver HomePod(string host = "192.168.1.25", string id = "AABBCCDDEEFF") =>
        new("airplay:" + id, "起居室", "homepod-mini", host, 7000, id, false);

    [Fact]
    public void Reads_a_homepod_advert_preferring_the_lan_address()
    {
        var r = AirPlayGroup.FromService("起居室", "_airplay._tcp", ["fe80::1", "169.254.3.4", "192.168.1.25"], 7000,
            ["deviceid=AA:BB:CC:DD:EE:FF", "model=AudioAccessory5,1", "features=0x1"]);
        Assert.NotNull(r);
        Assert.Equal("airplay:AABBCCDDEEFF", r!.Id);
        Assert.Equal("192.168.1.25", r.Host);
        Assert.Equal("homepod-mini", r.Kind);
        Assert.False(r.Restricted);
    }

    [Fact]
    public void Raop_name_carries_the_device_id_and_access_limit_is_read()
    {
        var r = AirPlayGroup.FromService("AABBCCDDEEFF@客厅音箱", "_raop._tcp", ["10.0.0.9"], 7000, ["am=AirPort10,115", "act=2"]);
        Assert.Equal("客厅音箱", r!.Name);
        Assert.Equal("airplay:AABBCCDDEEFF", r.Id);
        Assert.Equal("airplay", r.Kind);
        Assert.True(r.Restricted);
    }

    [Fact]
    public void No_ipv4_or_bad_port_is_no_receiver()
    {
        Assert.Null(AirPlayGroup.FromService("x", "_airplay._tcp", ["fe80::1", "224.0.0.251", "127.0.0.1"], 7000, []));
        Assert.Null(AirPlayGroup.FromService("x", "_airplay._tcp", ["192.168.1.2"], 0, []));
    }

    [Fact]
    public void Merge_keeps_the_airplay_advert_once()
    {
        var raop = HomePod() with { Port = 7001, Name = "raop" };
        var air = HomePod();
        var merged = AirPlayGroup.Merge([("_airplay._tcp", air), ("_raop._tcp", raop)]);
        Assert.Single(merged);
        Assert.Equal(7000, merged[0].Port);
    }

    [Fact]
    public void Endpoint_is_read_from_a_device_id()
    {
        Assert.Equal(Endpoint, AirPlayGroup.EndpointFromDeviceId(@"\\?\SWD#MMDEVAPI#" + Endpoint + "#{e6327cad-dcec-4949-ae8a-991e976a79d2}"));
        Assert.Null(AirPlayGroup.EndpointFromDeviceId("something else"));
    }

    [Fact]
    public void Validation_needs_two_distinct_usable_outputs()
    {
        var local = GroupMember.Windows(Endpoint, "扬声器");
        Assert.NotNull(AirPlayGroup.Validate([local]));
        Assert.Null(AirPlayGroup.Validate([local, GroupMember.AirPlay(HomePod())]));
        Assert.NotNull(AirPlayGroup.Validate([local, local]));
        Assert.NotNull(AirPlayGroup.Validate([local, GroupMember.AirPlay(HomePod("192.168.1.25", "A")), GroupMember.AirPlay(HomePod("192.168.1.25", "B"))]));
        Assert.NotNull(AirPlayGroup.Validate([local, GroupMember.AirPlay(HomePod() with { Restricted = true })]));
        Assert.NotNull(AirPlayGroup.Validate([local, GroupMember.AirPlay(HomePod("fe80::1"))]));
        var nine = Enumerable.Range(1, 9).Select(i => GroupMember.AirPlay(HomePod($"10.0.0.{i}", $"ID{i}"))).ToList();
        Assert.NotNull(AirPlayGroup.Validate(nine));
    }

    [Fact]
    public void Helper_arguments_follow_the_native_contract()
    {
        var pipe = AirPlayGroup.NewPipeName();
        Assert.True(AirPlayGroup.IsPipeName(pipe));
        var source = AirPlayGroup.NewSourceId();
        Assert.True(AirPlayGroup.IsSourceId(source));
        var args = AirPlayGroup.HelperArguments(pipe, 1234, 5678, 42, source,
            [GroupMember.AirPlay(HomePod()), GroupMember.Windows(Endpoint, "扬声器")]);
        Assert.Equal(["--group", "--pcm-pipe", pipe, "--pcm-parent-pid", "1234", "--pcm-parent-created-at", "5678",
            "--pcm-epoch", "42", "--source-id", source, "--local-endpoint", Endpoint,
            "--receiver-id", "airplay:AABBCCDDEEFF", "--host", "192.168.1.25", "--port", "7000",
            "--device-id", "AABBCCDDEEFF", "--name", "起居室"], args);
        Assert.Throws<ArgumentException>(() => AirPlayGroup.HelperArguments("bad", 1, 1, 1, source, [GroupMember.AirPlay(HomePod())]));
    }

    [Fact]
    public void Epochs_and_source_ids_are_valid()
    {
        for (var i = 0; i < 50; i++)
        {
            Assert.NotEqual(0UL, AirPlayGroup.NewEpoch());
            var id = AirPlayGroup.NewSourceId();
            Assert.Equal(0x02, Convert.ToByte(id[..2], 16) & 0x03);
        }
    }

    [Fact]
    public void Header_is_little_endian_gpcm()
    {
        var h = new byte[24];
        AirPlayGroup.WriteHeader(h, 0x0102030405060708, 1, 441);
        Assert.Equal("GPCM"u8.ToArray(), h[..4]);
        Assert.Equal(new byte[] { 8, 7, 6, 5, 4, 3, 2, 1 }, h[4..12]);
        Assert.Equal(1UL, BitConverter.ToUInt64(h, 12));
        Assert.Equal(441U, BitConverter.ToUInt32(h, 20));
        Assert.Throws<ArgumentOutOfRangeException>(() => AirPlayGroup.WriteHeader(h, 1, 1, 0));
        Assert.Throws<ArgumentOutOfRangeException>(() => AirPlayGroup.WriteHeader(h, 1, 1, AirPlayGroup.MaxPacketFrames + 1));
    }

    [Fact]
    public void Floats_become_clamped_stereo_pcm16()
    {
        var into = new short[8];
        Assert.Equal(2, AirPlayGroup.ToStereoPcm16([0.5f, -2f, 1f, float.NaN], 2, into));
        Assert.Equal(new short[] { 16384, -32767, 32767, 0 }, into[..4]);
        Assert.Equal(2, AirPlayGroup.ToStereoPcm16([0.25f, -0.25f], 1, into));
        Assert.Equal(new short[] { 8192, 8192, -8192, -8192 }, into[..4]);
        Assert.Equal(1, AirPlayGroup.ToStereoPcm16([0.1f, 0.2f, 0.9f, 0.9f, 0.9f, 0.9f], 6, into));
    }

    [Fact]
    public void Resampler_turns_48k_into_441k_continuously()
    {
        var rs = new StereoResampler(48000);
        Assert.False(rs.Passthrough);
        var total = 0;
        var last = short.MinValue;
        var monotonic = true;
        // A rising ramp split into 10 ms chunks stays a rising ramp with ~44.1 frames per 48.
        for (var chunk = 0; chunk < 100; chunk++)
        {
            var input = new short[480 * 2];
            for (var i = 0; i < 480; i++) input[2 * i] = input[2 * i + 1] = (short)((chunk * 480 + i) / 2);
            var output = rs.Process(input, 480);
            for (var i = 0; i < output.Length; i += 2)
            {
                if (output[i] < last) monotonic = false;
                last = output[i];
            }
            total += output.Length / 2;
        }
        Assert.True(monotonic);
        Assert.InRange(total, 44100 - 2, 44100 + 2);
        Assert.True(new StereoResampler(44100).Passthrough);
    }

    [Fact]
    public void Events_are_read()
    {
        var stats = AirPlayGroup.ParseEvent("{\"event\":\"stats\",\"timing\":{\"method\":\"protocol_plus_input_queue\",\"estimated_delay_ms\":1874.5,\"valid\":true},\"group\":{\"members\":2,\"airplay_members\":1,\"pcm_epoch\":42}}");
        Assert.Equal("stats", stats!.Event);
        Assert.Equal(1874.5, stats.EstimatedDelayMs);
        Assert.True(stats.TimingValid);
        Assert.Equal(42UL, stats.Epoch);
        Assert.Equal(2, stats.Members);
        Assert.Equal(1, stats.AirPlayMembers);
        var err = AirPlayGroup.ParseEvent("{\"event\":\"error\",\"message\":\"AirPlay connection timed out\"}");
        Assert.Equal("AirPlay connection timed out", err!.Message);
        Assert.Contains("超时", AirPlayGroup.Explain(err.Message));
        Assert.Null(AirPlayGroup.ParseEvent("not json"));
        Assert.Null(AirPlayGroup.ParseEvent("{\"no\":1}"));
        Assert.Null(AirPlayGroup.ParseEvent(""));
    }
}

public class AirPlayGroupOffsetTests
{
    private const string Endpoint = "{0.0.0.00000000}.{5c6a8e0b-1111-4a2b-9c3d-0123456789ab}";

    [Fact]
    public void Offset_command_matches_the_helper_grammar()
    {
        var line = AirPlayGroup.OffsetCommand(Endpoint, -180);
        Assert.Matches("""^\{"command":"set_local_offset","endpoint_hex":"(?:[0-9a-f]{2})+","offset_ms":-180\}$""", line);
        Assert.Contains(Convert.ToHexStringLower(System.Text.Encoding.UTF8.GetBytes(Endpoint)), line);
        Assert.EndsWith("\"offset_ms\":1000}", AirPlayGroup.OffsetCommand(Endpoint, 5000));
    }

    [Fact]
    public void Offsets_round_trip_and_skip_bad_lines()
    {
        var stored = AirPlayGroup.FormatOffsets(new Dictionary<string, int> { [Endpoint] = -120, ["{0.0.0.00000000}.{00000000-0000-0000-0000-000000000001}"] = 0 });
        Assert.Equal(Endpoint + "=-120", stored);
        var back = AirPlayGroup.ParseOffsets(stored + "\nnot-an-endpoint=40\n" + Endpoint.Replace("5c6a", "6c6a") + "=x\n");
        Assert.Single(back);
        Assert.Equal(-120, back[Endpoint]);
        Assert.Equal(1000, AirPlayGroup.ParseOffsets(Endpoint + "=99999")[Endpoint]);
        Assert.Empty(AirPlayGroup.ParseOffsets(null));
    }

    [Fact]
    public void Offset_text()
    {
        Assert.Equal("准时", AirPlayGroup.OffsetText(0));
        Assert.Equal("提前 120 毫秒", AirPlayGroup.OffsetText(-120));
        Assert.Equal("推迟 40 毫秒", AirPlayGroup.OffsetText(40));
    }
}
