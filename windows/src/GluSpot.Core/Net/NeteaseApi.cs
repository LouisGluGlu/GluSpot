using System.Text.Json.Nodes;

namespace GluSpot.Core.Net;

/// <summary>The NetEase operations the app uses; a port of <c>apple/GluSpot/Net/NeteaseApi.swift</c>
/// (same endpoints and crypto). Phase 1 covers sign-in, search and playing.</summary>
public sealed class NeteaseApi(NcmClient client)
{
    public NcmClient Client { get; } = client;

    internal static JsonObject Ok(JsonObject body)
    {
        var code = body.Int("code", -1);
        if (code is 301 or 401 or 403) throw new NcmException("auth_required", "登录已失效，请重新扫码登录");
        if (code != 200)
        {
            var m = body.Str("message");
            throw new NcmException("invalid_response", m.Length == 0 ? $"音乐服务请求失败（{code}）" : m);
        }
        return body;
    }

    // Sign-in

    public async Task<string> QrKeyAsync(CancellationToken ct = default)
    {
        var key = Ok(await Client.RequestAsync("/api/login/qrcode/unikey", new() { ["type"] = 3 }, ct: ct)).Str("unikey");
        if (key.Length == 0) throw new NcmException("invalid_response", "没有拿到登录二维码");
        return key;
    }

    public static string QrUrl(string key) => $"https://music.163.com/login?codekey={key}";

    public async Task<QrState> QrCheckAsync(string key, CancellationToken ct = default)
    {
        var body = await Client.RequestAsync("/api/login/qrcode/client/login", new() { ["key"] = key, ["type"] = 3 }, ct: ct);
        return QrStateOf(body.Int("code"));
    }

    internal static QrState QrStateOf(int code) => code switch
    {
        800 => QrState.Expired,
        801 => QrState.Waiting,
        802 => QrState.Scanned,
        803 => QrState.Confirmed,
        _ => throw new NcmException("invalid_response", "登录服务异常，请刷新二维码"),
    };

    public async Task<Account?> AccountAsync(CancellationToken ct = default)
    {
        var body = await Client.RequestAsync("/api/w/nuser/account/get", [], NcmClient.Crypto.Weapi, ct);
        var p = body.Obj("profile");
        if (body.Int("code") != 200 || p.Long("userId") <= 0) return null;
        return new Account(p.Str("userId"), p.Str("nickname"), Art.Https(p.Str("avatarUrl")));
    }

    // Library

    public async Task<IReadOnlyList<Song>> SearchAsync(string query, CancellationToken ct = default)
    {
        var body = Ok(await Client.RequestAsync("/api/cloudsearch/pc", new()
        {
            ["s"] = query, ["type"] = 1, ["limit"] = 30, ["offset"] = 0, ["total"] = true,
        }, ct: ct));
        return body.Obj("result").List("songs").Select(ParseSong).ToList();
    }

    public async Task<IReadOnlyList<Song>> DailySongsAsync(CancellationToken ct = default) =>
        Ok(await Client.RequestAsync("/api/v3/discovery/recommend/songs", [], NcmClient.Crypto.Weapi, ct))
            .Obj("data").List("dailySongs").Select(ParseSong).ToList();

    // Playing

    /// <summary>The level request over weapi, then eapi, then the older bitrate request.</summary>
    public async Task<AudioStream> StreamAsync(string id, string level = "exhigh", CancellationToken ct = default)
    {
        foreach (var crypto in new[] { NcmClient.Crypto.Weapi, NcmClient.Crypto.Eapi })
        {
            JsonObject? body = null;
            try
            {
                body = await Client.RequestAsync("/api/song/enhance/player/url/v1",
                    new() { ["ids"] = $"[{id}]", ["level"] = level, ["encodeType"] = "flac" }, crypto, ct);
            }
            catch (NcmException) { }
            if (StreamRow(body?.List("data").FirstOrDefault(), level) is { } s) return s;
        }
        JsonObject? older = null;
        try
        {
            older = await Client.RequestAsync("/api/song/enhance/player/url",
                new() { ["ids"] = $"[\"{id}\"]", ["br"] = Bitrate(level) }, ct: ct);
        }
        catch (NcmException) { }
        if (StreamRow(older?.List("data").FirstOrDefault(), level) is { } row)
        {
            var named = row.Type.Equals("flac", StringComparison.OrdinalIgnoreCase) ? "lossless"
                : row.Bitrate >= 320_000 ? "exhigh" : row.Bitrate >= 192_000 ? "higher" : "standard";
            return row with { Level = named };
        }
        throw new NcmException("not_playable", "平台未授权可播放地址");
    }

    internal static int Bitrate(string level) => level switch
    {
        "standard" => 128_000,
        "higher" => 192_000,
        "exhigh" => 320_000,
        _ => 999_000,
    };

    internal static AudioStream? StreamRow(JsonObject? row, string asked)
    {
        if (row is null) return null;
        if (!Uri.TryCreate(Art.Https(row.Str("url")), UriKind.Absolute, out var url)) return null;
        var level = row.Str("level");
        return new AudioStream(url, level.Length == 0 ? asked : level, row.Int("br"), row.Str("type"), row.Present("freeTrialInfo"));
    }

    public static Song ParseSong(JsonObject o)
    {
        var artists = o["ar"] is JsonArray ? o.List("ar") : o.List("artists");
        var album = o["al"] is JsonObject ? o.Obj("al") : o.Obj("album");
        bool? playable = o["privilege"] is JsonObject p ? p.Int("st") >= 0 && p.Int("pl") > 0 : null;
        return new Song(
            o.Str("id"), o.Str("name"), string.Join(" / ", artists.Select(a => a.Str("name"))),
            album.Str("name"), Art.Https(album.Str("picUrl")),
            o.Present("dt") ? o.Int("dt") : o.Int("duration"), playable);
    }
}
