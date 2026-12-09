using System.Globalization;
using System.Net;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using GluSpot.Core.Library;

namespace GluSpot.Core.Net;

/// <summary>QQ song ids ("qq:songmid:media_mid:songid", QqSong in MoreSearch.swift).</summary>
public static class QqIds
{
    public static bool IsQq(string id) => id.StartsWith("qq:", StringComparison.Ordinal);

    private static string[] Parts(string id) => id[3..].Split(':');

    public static (string Mid, string Media)? Mids(string id)
    {
        if (!IsQq(id)) return null;
        var p = Parts(id);
        if (p[0].Length == 0) return null;
        var media = p.Length > 1 ? p[1] : "";
        return (p[0], media.Length == 0 ? p[0] : media);
    }

    public static string Number(string id) => IsQq(id) && Parts(id) is { Length: > 2 } p ? p[2] : "";
}

/// <summary>What the QR sign-in says as it goes.</summary>
public abstract record QqLoginEvent
{
    public sealed record Code(byte[] Png) : QqLoginEvent;
    public sealed record Scanned : QqLoginEvent;
    public sealed record Done(Account Account) : QqLoginEvent;
    public sealed record Failed(string Why) : QqLoginEvent;
}

/// <summary>QQ 音乐 with the user's own account (QqMusic.swift, after @yakult-green-tea/qq-music-api 3.1.4, MIT). The
/// session and the device identity stay in their vaults, nothing in logs.</summary>
public sealed class QqMusic
{
    private static readonly HashSet<int> Rejected = [1000, 104401, 104400];
    private const string Secret = "ZdJqM15EeO2zWc08", AppKey = "0AND0HD6FE4HY80F", Channel = "10003505";
    private const string Modulus = "c4231830a2eb5fc2827170641e79d80fec51bda9a22e4b4ab37d1f205a4ae44d928cda25879f66a3429051663312a12"
        + "7faf8a246bdaaf63918417e90d7c95b5908aa6a2d0f852e4a6770294a548ac1c2fe8f1f252fb826f4ac86ab9a00e7ce4"
        + "7d002a56e7c4b51eb889acc60ca6adbc9f72e81f4d31b1dd7464805264530ab1d";
    private static readonly (string Level, string Prefix, string Ext, int Bitrate)[] Tiers =
        [("standard", "M500", ".mp3", 128_000), ("exhigh", "M800", ".mp3", 320_000), ("lossless", "F000", ".flac", 999_000)];

    private static readonly HttpClient Http = new(new HttpClientHandler { UseCookies = false, AutomaticDecompression = DecompressionMethods.All })
    {
        Timeout = TimeSpan.FromSeconds(15),
    };

    private readonly ICookieVault _credentialVault, _deviceVault;
    private readonly Dictionary<string, string> _device;
    private Dictionary<string, string>? _credential;

    public QqMusic(ICookieVault credential, ICookieVault device)
    {
        _credentialVault = credential;
        _deviceVault = device;
        _credential = credential.Load() is { } c && c.TryGetValue("musicid", out var mid) && mid.Length > 0 ? new(c) : null;
        if (device.Load() is { } d && d.ContainsKey("imei")) _device = new(d);
        else
        {
            _device = NewDevice();
            KeepDevice();
        }
    }

    public bool LoggedIn => _credential is not null;

    public void Logout()
    {
        _credential = null;
        _credentialVault.Clear();
    }

    private void KeepDevice() => _deviceVault.Save(_device);

    private static NcmException Error(string m, int code = 0) => new(code == 0 ? "qq" : $"qq{code}", m);

    private static string Digits(int n) => new(Enumerable.Range(0, n).Select(_ => "0123456789"[RandomNumberGenerator.GetInt32(10)]).ToArray());
    private static string Hex(int n) => new(Enumerable.Range(0, n).Select(_ => "0123456789abcdef"[RandomNumberGenerator.GetInt32(16)]).ToArray());

    /// <summary>One Android device as QQ sees it, made once and kept.</summary>
    private static Dictionary<string, string> NewDevice()
    {
        var body = "86" + Digits(12);
        var sum = 0;
        for (var i = 0; i < body.Length; i++)
        {
            var d = body[body.Length - 1 - i] - '0';
            if (i % 2 == 0) { d *= 2; if (d > 9) d -= 9; }
            sum += d;
        }
        return new()
        {
            ["display"] = $"QMAPI.{Digits(6)}.001",
            ["fingerprint"] = $"xiaomi/iarim/sagit:10/eomam.200122.001/{Digits(7)}:user/release-keys",
            ["procVersion"] = $"Linux 5.4.0-54-generic-{Hex(8)} (android-build@google.com)",
            ["imei"] = body + (10 - sum % 10) % 10,
            ["androidId"] = Hex(16), ["openUdid"] = Hex(32),
            ["qimei"] = "", ["qimei36"] = "", ["qimeiAt"] = "0", ["uid"] = "", ["sid"] = "",
        };
    }

    private string D(string key) => _device.GetValueOrDefault(key, "");

    /// <summary>Tencent's edges sometimes drop a handshake; a fresh attempt goes through.</summary>
    private static async Task<JsonNode> PostAsync(string url, JsonObject body, IReadOnlyDictionary<string, string> headers, CancellationToken ct)
    {
        Exception? last = null;
        for (var attempt = 1; attempt <= 3; attempt++)
        {
            try
            {
                using var r = new HttpRequestMessage(HttpMethod.Post, url) { Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json") };
                foreach (var (k, v) in headers) r.Headers.TryAddWithoutValidation(k, v);
                using var resp = await Http.SendAsync(r, ct);
                if (resp.StatusCode != HttpStatusCode.OK) throw Error("QQ 音乐请求失败");
                return JsonRead.Parse(await resp.Content.ReadAsStringAsync(ct)) as JsonObject ?? throw Error("QQ 音乐返回了无法识别的数据");
            }
            catch (Exception e) when (!ct.IsCancellationRequested && e is HttpRequestException or TaskCanceledException or NcmException or System.Text.Json.JsonException)
            {
                last = e;
                await Task.Delay(300 * attempt, ct);
            }
        }
        throw last as NcmException ?? Error("网络连接失败");
    }

    /// <summary>One musicu call; returns req_0.data. <paramref name="account"/> false: without the sign-in.</summary>
    private async Task<JsonNode> CallAsync(string module, string method, JsonObject param, IReadOnlyDictionary<string, string>? given = null,
        bool account = true, JsonObject? overrides = null, CancellationToken ct = default)
    {
        var cred = given ?? (account ? _credential : null);
        var comm = new JsonObject
        {
            ["ct"] = 11, ["cv"] = 14090008, ["v"] = 14090008, ["chid"] = Channel, ["tmeAppID"] = "qqmusic", ["QIMEI"] = D("qimei"), ["QIMEI36"] = D("qimei36"),
            ["OpenUDID"] = D("openUdid"), ["udid"] = D("openUdid"), ["OpenUDID2"] = D("openUdid"), ["aid"] = D("androidId"), ["os_ver"] = "10", ["phonetype"] = "MI 6",
            ["devicelevel"] = "29", ["newdevicelevel"] = "29", ["rom"] = D("fingerprint"),
        };
        if (D("uid").Length > 0) comm["uid"] = D("uid");
        if (D("sid").Length > 0) comm["sid"] = D("sid");
        var headers = new Dictionary<string, string> { ["User-Agent"] = "QQMusic 14090008(android 10)" };
        if (cred is not null)
        {
            var id = cred.GetValueOrDefault("musicid", "");
            var key = cred.GetValueOrDefault("musickey", "");
            comm["qq"] = id;
            comm["authst"] = key;
            comm["tmeLoginType"] = int.TryParse(cred.GetValueOrDefault("loginType", "6"), out var lt) ? lt : 6;
            headers["Cookie"] = $"uin={id}; qqmusic_uin={id}; qm_keyst={key}; qqmusic_key={key}";
        }
        if (overrides is not null) foreach (var (k, v) in overrides) comm[k] = v?.DeepClone();
        var o = await PostAsync("https://u.y.qq.com/cgi-bin/musicu.fcg",
            new JsonObject { ["comm"] = comm, ["req_0"] = new JsonObject { ["module"] = module, ["method"] = method, ["param"] = param } }, headers, ct);
        if (o["req_0"] is not JsonObject item) throw Error("QQ 音乐没有回应");
        var code = item.Int("code") != 0 ? item.Int("code") : o.Int("code");
        if (Rejected.Contains(code)) throw Error("QQ 音乐登录已失效", code);
        if (code != 0) throw Error($"QQ 音乐请求失败（{code}）", code);
        return item.Obj("data");
    }

    // Device

    private static byte[] Rsa(byte[] data)
    {
        using var rsa = RSA.Create();
        rsa.ImportParameters(new RSAParameters { Modulus = System.Convert.FromHexString(Modulus), Exponent = [1, 0, 1] });
        return rsa.Encrypt(data, RSAEncryptionPadding.Pkcs1);
    }

    private async Task EnsureQimeiAsync(CancellationToken ct)
    {
        var at = long.TryParse(D("qimeiAt"), out var t) ? t : 0;
        if (D("qimei").Length > 0 && D("qimei36").Length > 0 && DateTimeOffset.UtcNow.ToUnixTimeSeconds() - at < 86400) return;
        var now = DateTimeOffset.UtcNow;
        var ts = now.ToUnixTimeSeconds();
        var crypt = Hex(16);
        var nonce = Hex(16);
        var dated = new HashSet<int> { 1, 2, 13, 14, 17, 18, 21, 22, 25, 26, 29, 30, 33, 34, 37, 38 };
        var month = now.ToString("yyyy-MM", CultureInfo.InvariantCulture) + "-01";
        var a = Digits(6);
        var b = Digits(9);
        var beacon = string.Join(";", Enumerable.Range(1, 40).Select(k =>
            dated.Contains(k) ? $"k{k}:{month}{a}.{b}"
            : k == 3 ? "k3:0000000000000000"
            : k == 4 ? "k4:" + Hex(16).Replace('0', '1')
            : $"k{k}:{RandomNumberGenerator.GetInt32(10000)}")) + ";";
        var reserved = new JsonObject
        {
            ["harmony"] = "0", ["clone"] = "0", ["containe"] = "", ["oz"] = "UhYmelwouA+V2nPWbOvLTgN2/m8jwGB+yUB5v9tysQg=", ["oo"] = "Xecjt+9S1+f8Pz2VLSxgpw==",
            ["kelong"] = "0", ["uptimes"] = now.AddSeconds(-RandomNumberGenerator.GetInt32(14401)).ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture),
            ["multiUser"] = "0", ["bod"] = "Xiaomi", ["dv"] = "sagit", ["firstLevel"] = "", ["manufact"] = "Xiaomi", ["name"] = "MI 6", ["host"] = "se.infra",
            ["kernel"] = D("procVersion"),
        };
        var payload = new JsonObject
        {
            ["androidId"] = D("androidId"), ["platformId"] = 1, ["appKey"] = AppKey, ["appVersion"] = "14.9.0.8", ["beaconIdSrc"] = beacon, ["brand"] = "Xiaomi",
            ["channelId"] = Channel, ["cid"] = "", ["imei"] = D("imei"), ["imsi"] = "", ["mac"] = "", ["model"] = "MI 6", ["networkType"] = "unknown", ["oaid"] = "",
            ["osVersion"] = "Android 10,level 29", ["qimei"] = "", ["qimei36"] = "", ["sdkVersion"] = "1.2.13.6", ["targetSdkVersion"] = "33", ["audit"] = "",
            ["userId"] = "{}", ["packageId"] = "com.tencent.qqmusic", ["deviceType"] = "Phone", ["sdkName"] = "", ["reserved"] = reserved.ToJsonString(),
        };
        var key = System.Convert.ToBase64String(Rsa(Encoding.UTF8.GetBytes(crypt)));
        var parameters = System.Convert.ToBase64String(NcmCrypto.Aes(Encoding.UTF8.GetBytes(payload.ToJsonString()), crypt, crypt));
        var extra = $"{{\"appKey\":\"{AppKey}\"}}";
        var sign = NcmCrypto.Md5Hex(key + parameters + (ts * 1000).ToString(CultureInfo.InvariantCulture) + nonce + Secret + extra);
        var o = await PostAsync("https://api.tencentmusic.com/tme/trpc/proxy", new JsonObject
        {
            ["app"] = 0, ["os"] = 1,
            ["qimeiParams"] = new JsonObject { ["key"] = key, ["params"] = parameters, ["time"] = ts.ToString(CultureInfo.InvariantCulture), ["nonce"] = nonce, ["sign"] = sign, ["extra"] = extra },
        }, new Dictionary<string, string>
        {
            ["method"] = "GetQimei", ["service"] = "trpc.tme_datasvr.qimeiproxy.QimeiProxy", ["appid"] = "qimei_qq_android",
            ["sign"] = NcmCrypto.Md5Hex($"qimei_qq_androidpzAuCmaFAaFaHrdakPjLIEqKrGnSOOvH{ts}"), ["user-agent"] = "QQMusic",
            ["timestamp"] = ts.ToString(CultureInfo.InvariantCulture),
        }, ct);
        var inner = o.Str("data") is { Length: > 0 } text ? JsonRead.Parse(text) : o.Obj("data");
        var data = inner.Obj("data");
        if (data.Str("q16").Length == 0 || data.Str("q36").Length == 0) throw Error("QQ 音乐设备注册失败");
        _device["qimei"] = data.Str("q16");
        _device["qimei36"] = data.Str("q36");
        _device["qimeiAt"] = ts.ToString(CultureInfo.InvariantCulture);
        KeepDevice();
    }

    private async Task RefreshSessionAsync(CancellationToken ct)
    {
        var s = (await CallAsync("music.getSession.session", "GetSession", new JsonObject { ["uid"] = D("uid"), ["vkey"] = 0, ["caller"] = 0 }, account: false, ct: ct)).Obj("session");
        if (s.Str("uid").Length == 0 || s.Str("sid").Length == 0) throw Error("QQ 音乐会话初始化失败");
        _device["uid"] = s.Str("uid");
        _device["sid"] = s.Str("sid");
        KeepDevice();
    }

    // Sign-in

    /// <summary>One QR sign-in: the code, scanned, then done or failed.</summary>
    public async Task LoginAsync(Func<QqLoginEvent, Task> say, CancellationToken ct)
    {
        try
        {
            await EnsureQimeiAsync(ct);
            await RefreshSessionAsync(ct);
            var qr = await CallAsync("music.login.LoginServer", "CreateQRCode", new JsonObject { ["tmeAppID"] = "qqmusic", ["ct"] = 11, ["cv"] = 14090008 },
                account: false, overrides: new JsonObject { ["ct"] = 23, ["cv"] = 0 }, ct: ct);
            var id = qr.Str("qrcodeID");
            byte[] png;
            try { png = System.Convert.FromBase64String(qr.Str("qrcode").Split(',').Last()); }
            catch (FormatException) { png = []; }
            if (id.Length == 0 || png.Length <= 8) throw Error("QQ 音乐二维码获取失败");
            var push = new QqPush();
            try
            {
                await push.ConnectAsync(id, ct);
                await push.SubscribeAsync(id, ct);
                await say(new QqLoginEvent.Code(png));
                var deadline = DateTime.UtcNow.AddSeconds(180);
                var reconnects = 0;
                while (!ct.IsCancellationRequested)
                {
                    var left = deadline - DateTime.UtcNow;
                    if (left <= TimeSpan.Zero) { await say(new QqLoginEvent.Failed("二维码已过期")); return; }
                    (string Type, JsonNode Payload)? next;
                    try { next = await push.NextPublishAsync(left, ct); }
                    catch (Exception) when (!ct.IsCancellationRequested)
                    {
                        // The broker drops a quiet listener now and then; the code stays valid.
                        if (++reconnects > 20) throw;
                        push.Dispose();
                        await Task.Delay(Math.Min(3000, 300 * reconnects), ct);
                        push = new QqPush();
                        try { await push.ConnectAsync(id, ct); await push.SubscribeAsync(id, ct); }
                        catch (Exception) when (!ct.IsCancellationRequested) { }
                        continue;
                    }
                    if (next is not { } n) continue;
                    switch (n.Type)
                    {
                        case "scanned": await say(new QqLoginEvent.Scanned()); break;
                        case "cookies" or "authorized": await say(new QqLoginEvent.Done(await FinishAsync(id, n.Payload, ct))); return;
                        case "canceled": await say(new QqLoginEvent.Failed("已在手机上取消")); return;
                        case "timeout": await say(new QqLoginEvent.Failed("二维码已过期")); return;
                        case "loginFailed": await say(new QqLoginEvent.Failed("QQ 音乐拒绝了这次登录")); return;
                    }
                }
            }
            finally { push.Dispose(); }
        }
        catch (Exception e) when (!ct.IsCancellationRequested && e is not OperationCanceledException)
        {
            await say(new QqLoginEvent.Failed(e is NcmException n ? n.Message : "QQ 音乐登录失败"));
        }
    }

    private async Task<Account> FinishAsync(string qr, JsonNode payload, CancellationToken ct)
    {
        var c = payload.Obj("cookies");
        var id = c.Obj("qqmusic_uin").Str("value");
        var token = c.Obj("qqmusic_key").Str("value");
        if (id.Length == 0 || token.Length == 0) throw Error("QQ 音乐没有给出登录凭证");
        var cred = new Dictionary<string, string> { ["musicid"] = id, ["musickey"] = token, ["loginType"] = "6", ["encryptUin"] = "" };
        try
        {
            var d = await CallAsync("music.login.LoginServer", "Login",
                new JsonObject { ["musicid"] = long.TryParse(id, out var n) ? n : 0, ["qrCodeID"] = qr, ["token"] = token },
                account: false, overrides: new JsonObject { ["tmeLoginType"] = 6 }, ct: ct);
            var mid = d.Str("str_musicid") is { Length: > 0 } s && s != "0" ? s : d.Str("musicid");
            if (mid.Length > 0 && d.Str("musickey").Length > 0)
                cred = new() { ["musicid"] = mid, ["musickey"] = d.Str("musickey"), ["loginType"] = d.Int("loginType", 6).ToString(CultureInfo.InvariantCulture), ["encryptUin"] = d.Str("encryptUin") };
        }
        catch (NcmException) { }
        var account = await ProfileAsync(cred, ct);
        _credential = cred;
        _credentialVault.Save(cred);
        return account;
    }

    private async Task<Account> ProfileAsync(IReadOnlyDictionary<string, string> cred, CancellationToken ct)
    {
        var d = await CallAsync("music.UserInfo.userInfoServer", "GetLoginUserInfo", [], cred, ct: ct);
        var i = d["info"] is JsonObject info ? info : d;
        string First(params string[] keys) => keys.Select(k => i.Str(k)).FirstOrDefault(v => v.Length > 0) ?? "";
        var nick = First("nick", "nickname");
        return new Account(cred["musicid"], nick.Length == 0 ? "QQ 音乐用户" : nick, Art.Https(First("logo", "avatarUrl")));
    }

    /// <summary>The signed-in profile; null (and signed out) when QQ no longer takes the session.</summary>
    public async Task<Account?> AccountAsync(CancellationToken ct = default)
    {
        if (_credential is not { } cred) return null;
        try { return await ProfileAsync(cred, ct); }
        catch (NcmException e) when (Rejected.Any(c => e.Code == $"qq{c}")) { Logout(); return null; }
        catch (NcmException) { return new Account(cred["musicid"], "QQ 音乐", ""); }
    }

    // Catalog

    /// <summary>The client's own search, which needs the device context when nobody is signed in; else the web's.</summary>
    public async Task<IReadOnlyList<Song>> SearchAsync(string query, CancellationToken ct = default)
    {
        if (_credential is null)
        {
            try { await EnsureQimeiAsync(ct); } catch (NcmException) { }
            if (D("uid").Length == 0) { try { await RefreshSessionAsync(ct); } catch (NcmException) { } }
        }
        foreach (var method in new[] { "DoSearchForQQMusicDesktop", "DoSearchForQQMusicLite", "DoSearchForQQMusicMobile" })
        {
            ct.ThrowIfCancellationRequested();
            JsonNode d;
            try
            {
                d = await CallAsync("music.search.SearchCgiService", method, new JsonObject
                {
                    ["query"] = query, ["search_type"] = 0, ["num_per_page"] = 30, ["page_num"] = 1, ["searchid"] = Hex(16), ["highlight"] = 0, ["grp"] = 1,
                }, ct: ct);
            }
            catch (NcmException) { continue; }
            var b = d.Obj("body");
            foreach (var list in new[] { b.Obj("song").List("list"), b.List("item_song"), b.Obj("item_song").List("items") })
            {
                var songs = list.Select(ChartSources.QqSong).OfType<Song>().ToList();
                if (songs.Count > 0) return songs;
            }
        }
        return await WebSearchAsync(query, ct);
    }

    /// <summary>QQ's web search, which needs no account (MoreSearch.qq).</summary>
    private static async Task<IReadOnlyList<Song>> WebSearchAsync(string query, CancellationToken ct)
    {
        try
        {
            using var r = new HttpRequestMessage(HttpMethod.Get,
                "https://c.y.qq.com/soso/fcgi-bin/client_search_cp?p=1&n=30&new_json=1&format=json&cr=1&t=0&w=" + Uri.EscapeDataString(query));
            r.Headers.TryAddWithoutValidation("Referer", "https://y.qq.com/");
            r.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0");
            using var resp = await Http.SendAsync(r, ct);
            var o = JsonRead.Parse(await resp.Content.ReadAsStringAsync(ct));
            return o.Obj("data").Obj("song").List("list").Select(ChartSources.QqSong).OfType<Song>().ToList();
        }
        catch (Exception e) when (e is HttpRequestException or System.Text.Json.JsonException || e is TaskCanceledException && !ct.IsCancellationRequested)
        {
            return [];
        }
    }

    /// <summary>A playable address at the level asked for, trying lower tiers when refused.</summary>
    public async Task<AudioStream> StreamAsync(string id, string level, CancellationToken ct = default)
    {
        if (QqIds.Mids(id) is not { } m) throw Error("不是 QQ 音乐的歌曲");
        var want = level switch { "standard" or "higher" => 0, "exhigh" => 1, _ => 2 };
        for (var i = want; i >= 0; i--)
        {
            var t = Tiers[i];
            JsonNode d;
            try
            {
                d = await CallAsync("music.vkey.GetVkey", "UrlGetVkey", new JsonObject
                {
                    ["filename"] = new JsonArray($"{t.Prefix}{m.Mid}{m.Media}{t.Ext}"), ["guid"] = Hex(32), ["songmid"] = new JsonArray(m.Mid),
                    ["songtype"] = new JsonArray(0), ["uin"] = _credential?.GetValueOrDefault("musicid") ?? "0", ["ctx"] = 0,
                }, ct: ct);
            }
            catch (NcmException) { continue; }
            var purl = d.List("midurlinfo").FirstOrDefault()?.Str("purl") ?? "";
            if (purl.Length == 0) continue;
            var sip = (d["sip"] as JsonArray)?.Select(x => x?.GetValue<string>() ?? "").Where(x => x.Length > 0).ToList() ?? [];
            var host = sip.FirstOrDefault(x => !x.StartsWith("http://ws", StringComparison.Ordinal)) ?? sip.FirstOrDefault() ?? "http://sjy6.stream.qqmusic.qq.com/";
            if (Uri.TryCreate(Art.Https(host + purl), UriKind.Absolute, out var url)) return new AudioStream(url, t.Level, t.Bitrate, t.Ext[1..], false);
        }
        throw Error(_credential is null ? "登录 QQ 音乐后才能播放" : "QQ 音乐没有这首歌的播放权限");
    }

    /// <summary>The same song on QQ, when it has a confident match (title, artist, length).</summary>
    public async Task<string?> TwinAsync(Song song, CancellationToken ct = default)
    {
        string? best = null;
        var top = 2;
        var hits = await SearchAsync(string.Join(" ", new[] { song.Title, song.Artist }.Where(s => s.Length > 0)), ct);
        foreach (var h in hits.Where(h => TrackMatch.SameSinger(song.Artist, h.Artist) && TrackMatch.SameVersion(song.Title, h.Title)))
        {
            var s = Charts.Score(song, h.Title, h.Artist, h.DurationMs);
            if (s > top) { best = h.Id; top = s; }
        }
        return best;
    }

    // Playlists (catalog in QqMusic.swift)

    /// <summary>The account's 我喜欢 as a playlist id.</summary>
    public const string Liked = "qq:dir:201";

    /// <summary>Playlist id → the account's directory number, which the write calls want.</summary>
    private readonly Dictionary<string, int> _dirs = [];

    private static string Cover(JsonNode? p) =>
        Art.Https(new[] { "bigpicUrl", "picUrl", "picurl", "coverUrl", "logo", "albumPicUrl" }.Select(k => p.Str(k)).FirstOrDefault(v => v.Length > 0) ?? "");

    /// <summary>The account's own playlists (我喜欢 first, as QQ lists it) and those it collected.</summary>
    public async Task<IReadOnlyList<Playlist>> PlaylistsAsync(CancellationToken ct = default)
    {
        if (_credential is not { } cred) return [];
        var output = new List<Playlist>();
        var mine = await CallAsync("music.musicasset.PlaylistBaseRead", "GetPlaylistByUin", new JsonObject { ["uin"] = cred.GetValueOrDefault("musicid", "") }, ct: ct);
        foreach (var p in mine.List("v_playlist"))
        {
            var dir = p.Int("dirId", p.Int("dirid"));
            var id = dir == 201 ? Liked : "qq:tid:" + p.Str("tid");
            _dirs[id] = dir;
            var name = p.Str("dirName").Length == 0 ? p.Str("title") : p.Str("dirName");
            output.Add(new Playlist(id, dir == 201 ? "我喜欢" : name, Cover(p), p.Int("songNum", p.Int("song_cnt")), true));
        }
        if (cred.GetValueOrDefault("encryptUin", "") is { Length: > 0 } enc)
        {
            try
            {
                var fav = await CallAsync("music.musicasset.PlaylistFavRead", "CgiGetPlaylistFavInfo", new JsonObject { ["uin"] = enc, ["offset"] = 0, ["size"] = 100 }, ct: ct);
                foreach (var p in fav.List("v_list"))
                    output.Add(new Playlist("qq:tid:" + p.Str("tid"), p.Str("name").Length == 0 ? p.Str("dirName") : p.Str("name"), Cover(p), p.Int("songnum", p.Int("songNum")), false));
            }
            catch (NcmException) { }
        }
        var seen = new HashSet<string>();
        return output.Where(p => seen.Add(p.Id)).ToList();
    }

    public async Task<IReadOnlyList<Song>> PlaylistTracksAsync(string id, CancellationToken ct = default)
    {
        if (_credential is not { } cred) throw Error("登录 QQ 音乐后才能查看");
        var songs = new List<Song>();
        if (id.StartsWith("qq:dir:", StringComparison.Ordinal))
        {
            for (var begin = 0; begin < 2000; begin += 100)
            {
                var d = await CallAsync("music.srfDissInfo.DissInfo", "CgiGetDiss", new JsonObject
                {
                    ["disstid"] = 0, ["dirid"] = int.TryParse(id[7..], out var dn) ? dn : 201, ["tag"] = true, ["song_begin"] = begin, ["song_num"] = 100,
                    ["userinfo"] = true, ["orderlist"] = true, ["enc_host_uin"] = cred.GetValueOrDefault("encryptUin", ""),
                }, ct: ct);
                var page = d.List("songlist").Select(ChartSources.QqSong).OfType<Song>().ToList();
                songs.AddRange(page);
                var total = d.Int("total_song_num", int.MaxValue);
                if (page.Count == 0 || songs.Count >= total) break;
            }
        }
        else if (long.TryParse(id.Replace("qq:tid:", ""), out var tid))
        {
            var d = await CallAsync("music.srfDissInfo.aiDissInfo", "uniform_get_Dissinfo", new JsonObject
            {
                ["disstid"] = tid, ["userinfo"] = 1, ["tag"] = 1, ["orderlist"] = 1, ["song_begin"] = 0, ["song_num"] = 1000, ["onlysonglist"] = 0, ["enc_host_uin"] = "",
            }, ct: ct);
            songs.AddRange(d.List("songlist").Select(ChartSources.QqSong).OfType<Song>());
        }
        return songs;
    }

    private async Task<int> DirAsync(string playlistId, CancellationToken ct)
    {
        if (playlistId == Liked) return 201;
        if (!_dirs.ContainsKey(playlistId)) { try { await PlaylistsAsync(ct); } catch (NcmException) { } }
        return _dirs.TryGetValue(playlistId, out var d) ? d : throw Error("找不到这个 QQ 歌单");
    }

    /// <summary>Songs (numeric ids) into one of the user's playlists or out of it; 80092: already so.</summary>
    public async Task SetInPlaylistAsync(string playlistId, IReadOnlyList<string> numbers, bool add, CancellationToken ct = default)
    {
        if (numbers.Count == 0) return;
        var d = await DirAsync(playlistId, ct);
        var songs = new JsonArray(numbers.Select(n => long.TryParse(n, out var v) ? v : 0).Where(v => v > 0)
            .Select(v => (JsonNode)new JsonObject { ["songId"] = v, ["songType"] = 0 }).ToArray());
        try
        {
            await CallAsync("music.musicasset.PlaylistDetailWrite", add ? "AddSonglist" : "DelSonglist",
                new JsonObject { ["dirId"] = d, ["tid"] = 0, ["bFmtUtf8"] = true, ["v_songInfo"] = songs }, ct: ct);
        }
        catch (NcmException e) when (e.Code == "qq80092") { }
    }

    /// <summary>Deletes one of the user's own playlists (我喜欢 never).</summary>
    public async Task DeletePlaylistAsync(string playlistId, CancellationToken ct = default)
    {
        if (playlistId == Liked) throw Error("「我喜欢」不能删除");
        await CallAsync("music.musicasset.PlaylistBaseWrite", "DelPlaylist", new JsonObject { ["dirId"] = await DirAsync(playlistId, ct) }, ct: ct);
    }
}

/// <summary>Just enough MQTT 5 over a WebSocket for QQ's QR events (QqPush in QqMusic.swift).</summary>
internal sealed class QqPush : IDisposable
{
    private ClientWebSocket? _socket;
    private readonly List<byte> _buffer = [];
    private CancellationTokenSource? _pinger;

    internal sealed class BrokenException() : Exception("QQ 音乐推送连接断开");

    internal static byte[] VarInt(int v)
    {
        var output = new List<byte>();
        var n = v;
        do
        {
            var d = (byte)(n % 128);
            n /= 128;
            output.Add(n > 0 ? (byte)(d | 0x80) : d);
        } while (n > 0);
        return [.. output];
    }

    internal static (int Value, int Size)? ReadVarInt(IReadOnlyList<byte> b, int at)
    {
        int mul = 1, v = 0;
        for (var i = 0; i < 4; i++)
        {
            if (at + i >= b.Count) return null;
            v += (b[at + i] & 0x7F) * mul;
            if ((b[at + i] & 0x80) == 0) return (v, i + 1);
            mul *= 128;
        }
        throw new BrokenException();
    }

    private static byte[] Utf8(string s)
    {
        var d = Encoding.UTF8.GetBytes(s);
        return [(byte)(d.Length >> 8), (byte)(d.Length & 255), .. d];
    }

    private static byte[] Props(string? auth, (string, string)[] users)
    {
        var d = new List<byte>();
        if (auth is not null) { d.Add(0x15); d.AddRange(Utf8(auth)); }
        foreach (var (k, v) in users) { d.Add(0x26); d.AddRange(Utf8(k)); d.AddRange(Utf8(v)); }
        return [.. VarInt(d.Count), .. d];
    }

    private static byte[] Wrap(byte head, byte[] body) => [head, .. VarInt(body.Length), .. body];

    internal static byte[] ConnectPacket(string client, string qr) =>
        Wrap(0x10, [.. Utf8("MQTT"), 5, 2, 0, 45, .. Props("pass", [("tmeAppID", "qqmusic"), ("business", "management"), ("hashTag", qr),
            ("clientTag", "management.user"), ("userID", qr)]), .. Utf8(client)]);

    /// <summary>Properties at <paramref name="at"/>: where they end, the server reference, the user properties.</summary>
    internal static (int End, string Reference, Dictionary<string, string> Users) Properties(IReadOnlyList<byte> b, int at)
    {
        var l = ReadVarInt(b, at) ?? throw new BrokenException();
        var c = at + l.Size;
        var end = c + l.Value;
        var reference = "";
        var users = new Dictionary<string, string>();
        if (end > b.Count) throw new BrokenException();
        string Text()
        {
            if (c + 2 > end) throw new BrokenException();
            var n = b[c] << 8 | b[c + 1];
            if (c + 2 + n > end) throw new BrokenException();
            var s = Encoding.UTF8.GetString(b.Skip(c + 2).Take(n).ToArray());
            c += 2 + n;
            return s;
        }
        while (c < end)
        {
            var id = b[c++];
            switch (id)
            {
                case 0x26: var k = Text(); users[k] = Text(); break;
                case 0x1C: reference = Text(); break;
                case 0x03 or 0x08 or 0x12 or 0x15 or 0x1A or 0x1F or 0x09 or 0x16: Text(); break;
                case 0x13 or 0x21 or 0x22 or 0x23: c += 2; break;
                case 0x02 or 0x11 or 0x18 or 0x27: c += 4; break;
                case 0x01 or 0x17 or 0x19 or 0x24 or 0x25 or 0x28 or 0x29 or 0x2A: c += 1; break;
                case 0x0B: c += (ReadVarInt(b, c) ?? throw new BrokenException()).Size; break;
                default: throw new BrokenException();
            }
        }
        return (end, reference, users);
    }

    private Task SendAsync(byte[] b, CancellationToken ct) =>
        _socket?.SendAsync(b, WebSocketMessageType.Binary, true, ct) ?? Task.CompletedTask;

    private async Task<byte[]> NextAsync(TimeSpan within, CancellationToken ct)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        limit.CancelAfter(within);
        var chunk = new byte[8192];
        while (true)
        {
            if (_buffer.Count >= 2 && ReadVarInt(_buffer, 1) is { } l && 1 + l.Size + l.Value <= _buffer.Count)
            {
                var p = _buffer.GetRange(0, 1 + l.Size + l.Value).ToArray();
                _buffer.RemoveRange(0, p.Length);
                return p;
            }
            if (_socket is null) throw new BrokenException();
            WebSocketReceiveResult r;
            try { r = await _socket.ReceiveAsync(chunk, limit.Token); }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested) { throw new BrokenException(); }
            catch (WebSocketException) { throw new BrokenException(); }
            if (r.MessageType == WebSocketMessageType.Close) throw new BrokenException();
            _buffer.AddRange(chunk.Take(r.Count));
        }
    }

    public async Task ConnectAsync(string qr, CancellationToken ct)
    {
        var path = "/ws/handshake";
        for (var redirect = 0; redirect <= 3; redirect++)
        {
            _socket?.Dispose();
            _buffer.Clear();
            _socket = new ClientWebSocket();
            _socket.Options.AddSubProtocol("mqtt");
            _socket.Options.KeepAliveInterval = TimeSpan.Zero;
            try { await _socket.ConnectAsync(new Uri("wss://mu.y.qq.com" + path), ct); }
            catch (WebSocketException) { throw new BrokenException(); }
            await SendAsync(ConnectPacket($"{DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()}{RandomNumberGenerator.GetInt32(1000, 10000)}", qr), ct);
            var p = await NextAsync(TimeSpan.FromSeconds(20), ct);
            if (ReadVarInt(p, 1) is not { } l || p.Length <= 2 + l.Size) throw new BrokenException();
            var reason = p[2 + l.Size];
            if (reason == 0)
            {
                var socket = _socket;
                _pinger = new CancellationTokenSource();
                var stop = _pinger.Token;
                _ = Task.Run(async () =>
                {
                    while (!stop.IsCancellationRequested)
                    {
                        try
                        {
                            await Task.Delay(30_000, stop);
                            await socket.SendAsync(new byte[] { 0xC0, 0 }, WebSocketMessageType.Binary, true, stop);
                        }
                        catch (Exception) { return; }
                    }
                }, stop);
                return;
            }
            var reference = Properties(p, 3 + l.Size).Reference;
            if (reason is not (0x9C or 0x9D) || reference.Length == 0 || redirect >= 3) throw new BrokenException();
            var parts = path.Split('/').ToList();
            if (parts[^1] == "") parts.RemoveAt(parts.Count - 1);
            if (parts[^1].Contains(':')) parts[^1] = reference; else parts.Add(reference);
            path = string.Join("/", parts);
        }
    }

    public async Task SubscribeAsync(string qr, CancellationToken ct)
    {
        await SendAsync(Wrap(0x82, [0, 1, .. Props(null, [("authorization", "tmelogin"), ("pubsub", "unicast")]), .. Utf8("management.qrcode_login/" + qr), 0]), ct);
        while (true)
        {
            var p = await NextAsync(TimeSpan.FromSeconds(20), ct);
            if (p[0] >> 4 == 9)
            {
                if (p[^1] >= 0x80) throw new BrokenException();
                return;
            }
        }
    }

    /// <summary>The next PUBLISH's event and payload; null for other packets.</summary>
    public async Task<(string Type, JsonNode Payload)?> NextPublishAsync(TimeSpan within, CancellationToken ct)
    {
        var p = await NextAsync(within, ct);
        if (p[0] >> 4 != 3 || ReadVarInt(p, 1) is not { } l || p.Length <= 2 + l.Size) return null;
        var c = 1 + l.Size;
        c += 2 + (p[c] << 8 | p[c + 1]);
        if (((p[0] >> 1) & 3) > 0) c += 2;
        var x = Properties(p, c);
        JsonNode payload;
        try { payload = JsonRead.Parse(Encoding.UTF8.GetString(p, x.End, p.Length - x.End)) ?? new JsonObject(); }
        catch (System.Text.Json.JsonException) { payload = new JsonObject(); }
        return (x.Users.GetValueOrDefault("type", ""), payload);
    }

    public void Dispose()
    {
        _pinger?.Cancel();
        try { _socket?.Abort(); } catch (Exception) { }
        _socket?.Dispose();
        _socket = null;
    }
}
