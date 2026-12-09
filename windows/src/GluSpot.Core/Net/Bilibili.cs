using System.Net;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using GluSpot.Core.Library;

namespace GluSpot.Core.Net;

public sealed record BiliAccount(string Name, string Face, bool Vip);

/// <summary>One audio track a video offers: Hi-Res FLAC, Dolby, or AAC.</summary>
public sealed record BiliStream(int Id, string Label, string Codec, int Bandwidth, string Url)
{
    /// <summary>The same track on Bilibili's other servers, tried in turn when one cannot be reached.</summary>
    public IReadOnlyList<string> Backups { get; init; } = [];

    public IEnumerable<string> Urls => new[] { Url }.Concat(Backups);

    /// <summary>Lossless, then Dolby, then bitrate.</summary>
    public int Rank
    {
        get
        {
            var c = Codec.ToLowerInvariant();
            return (c.Contains("flac") ? 3_000_000 : c.Contains("ec-3") || c.Contains("ac-3") ? 2_000_000 : 0) + Bandwidth;
        }
    }
}

/// <summary>The upload a song plays from, and its tracks.</summary>
public sealed record BiliAudio(string Bvid, BiliStream Stream, IReadOnlyList<BiliStream> Streams);

/// <summary>Bilibili's web API, as a guest or signed in (Bilibili.swift). Used only where a song has no better source.
/// The sign-in cookies stay in <paramref name="vault"/>.</summary>
public sealed partial class Bilibili(ICookieVault vault)
{
    public const string Agent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

    /// <summary>What the audio servers want with every request.</summary>
    public static readonly IReadOnlyDictionary<string, string> StreamHeaders = new Dictionary<string, string>
    {
        ["User-Agent"] = Agent, ["Referer"] = "https://www.bilibili.com/",
    };

    private static readonly int[] Order =
    [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49, 33, 9, 42, 19, 29, 28,
        14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52,
    ];

    private static readonly HttpClient Http = new(new HttpClientHandler { UseCookies = false, AutomaticDecompression = DecompressionMethods.All })
    {
        Timeout = TimeSpan.FromSeconds(15),
    };

    private readonly SemaphoreSlim _gate = new(1, 1);
    private Dictionary<string, string> _guest = [];
    private Dictionary<string, string> _login = vault.Load() is { } saved ? new(saved) : [];
    private string _mixinKey = "";
    private DateTime _mixinAt = DateTime.MinValue;
    private readonly Dictionary<string, (BiliAudio Audio, DateTime At)> _found = [];
    private readonly Dictionary<string, int> _picked = [];

    public bool LoggedIn => _login.GetValueOrDefault("SESSDATA", "").Length > 0;

    public void Logout()
    {
        _login = [];
        _mixinKey = "";
        vault.Clear();
    }

    private static NcmException Error(string m) => new("bili", m);

    public static string Enc(string s)
    {
        var b = new System.Text.StringBuilder();
        foreach (var by in System.Text.Encoding.UTF8.GetBytes(s))
        {
            var c = (char)by;
            if (by < 128 && (char.IsAsciiLetterOrDigit(c) || "-_.~*".Contains(c))) b.Append(c);
            else b.Append('%').Append(by.ToString("X2"));
        }
        return b.ToString();
    }

    public static string Mixin(string raw) => new(Order.Where(i => i < raw.Length).Select(i => raw[i]).Take(32).ToArray());

    [GeneratedRegex("<[^>]+>")] private static partial Regex Tags();

    public static string Clean(string s) =>
        new[] { ("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">") }
            .Aggregate(Tags().Replace(s, ""), (t, r) => t.Replace(r.Item1, r.Item2)).Trim();

    public static int ClockMs(string s) =>
        s.Split(':').Select(p => int.TryParse(p.Trim(), out var n) ? (int?)n : null).OfType<int>().Aggregate(0, (a, n) => a * 60 + n) * 1000;

    private static Dictionary<string, string> CookiesOf(HttpResponseMessage r)
    {
        var got = new Dictionary<string, string>();
        if (!r.Headers.TryGetValues("Set-Cookie", out var lines)) return got;
        foreach (var line in lines)
        {
            var pair = line.Split(';')[0];
            var eq = pair.IndexOf('=');
            if (eq > 0) got[pair[..eq].Trim()] = pair[(eq + 1)..].Trim();
        }
        return got;
    }

    private static string Query(IReadOnlyDictionary<string, string> p) =>
        string.Join("&", p.OrderBy(e => e.Key, StringComparer.Ordinal).Select(e => Enc(e.Key) + "=" + Enc(e.Value)));

    private async Task<JsonNode> GetAsync(string url, IReadOnlyDictionary<string, string>? query = null, int[]? ok = null, CancellationToken ct = default)
    {
        var q = query is null ? "" : Query(query);
        var site = url.Contains("/search/") ? "https://search.bilibili.com/" : "https://www.bilibili.com/";
        using var r = new HttpRequestMessage(HttpMethod.Get, q.Length == 0 ? url : url + "?" + q);
        r.Headers.TryAddWithoutValidation("User-Agent", Agent);
        r.Headers.TryAddWithoutValidation("Referer", site);
        r.Headers.TryAddWithoutValidation("Origin", site.TrimEnd('/'));
        var all = new Dictionary<string, string>(_guest);
        foreach (var (k, v) in _login) all[k] = v;
        if (all.Count > 0) r.Headers.TryAddWithoutValidation("Cookie", string.Join("; ", all.Select(e => $"{e.Key}={e.Value}")));
        try
        {
            using var resp = await Http.SendAsync(r, ct);
            if (resp.StatusCode != HttpStatusCode.OK) throw Error("B 站请求失败");
            var o = JsonRead.Parse(await resp.Content.ReadAsStringAsync(ct)) ?? throw Error("B 站请求失败");
            if (!(ok ?? [0]).Contains(o.Int("code"))) throw Error($"B 站请求失败（{o.Int("code")}）");
            return o;
        }
        catch (Exception e) when (e is HttpRequestException or System.Text.Json.JsonException || e is TaskCanceledException && !ct.IsCancellationRequested)
        {
            throw Error("连不上 B 站");
        }
    }

    private async Task EnsureAsync(CancellationToken ct)
    {
        if (_guest.ContainsKey("buvid3") && _mixinKey.Length > 0 && DateTime.UtcNow - _mixinAt < TimeSpan.FromHours(6)) return;
        try
        {
            using var home = new HttpRequestMessage(HttpMethod.Get, "https://www.bilibili.com/");
            home.Headers.TryAddWithoutValidation("User-Agent", Agent);
            using var resp = await Http.SendAsync(home, ct);
            foreach (var (k, v) in CookiesOf(resp)) _guest[k] = v;
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested) { }
        try
        {
            var spi = (await GetAsync("https://api.bilibili.com/x/frontend/finger/spi", ct: ct)).Obj("data");
            if (spi.Str("b_3").Length > 0) _guest["buvid3"] = spi.Str("b_3");
            if (spi.Str("b_4").Length > 0) _guest["buvid4"] = spi.Str("b_4");
        }
        catch (NcmException) { }
        // A guest gets -101 (not signed in) here, with the signing key all the same.
        var img = (await GetAsync("https://api.bilibili.com/x/web-interface/nav", ok: [0, -101], ct: ct)).Obj("data").Obj("wbi_img");
        static string Name(string u) => u.Split('/').LastOrDefault()?.Split('.').FirstOrDefault() ?? "";
        _mixinKey = Mixin(Name(img.Str("img_url")) + Name(img.Str("sub_url")));
        if (_mixinKey.Length < 32) throw Error("B 站没有给签名密钥");
        _mixinAt = DateTime.UtcNow;
    }

    private Dictionary<string, string> Signed(IReadOnlyDictionary<string, string> p)
    {
        var all = p.ToDictionary(e => e.Key, e => new string(e.Value.Where(c => !"!'()*".Contains(c)).ToArray()));
        all["wts"] = DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString(System.Globalization.CultureInfo.InvariantCulture);
        all["w_rid"] = NcmCrypto.Md5Hex(Query(all) + _mixinKey);
        return all;
    }

    public async Task<IReadOnlyList<BiliMatch.Video>> SearchAsync(string keyword, int length = 0, CancellationToken ct = default)
    {
        await EnsureAsync(ct);
        var p = new Dictionary<string, string> { ["search_type"] = "video", ["keyword"] = keyword, ["page"] = "1" };
        if (length > 0) p["duration"] = length.ToString(System.Globalization.CultureInfo.InvariantCulture);
        var data = (await GetAsync("https://api.bilibili.com/x/web-interface/wbi/search/type", Signed(p), ct: ct)).Obj("data");
        if (!data.Present("result") && data.Present("v_voucher"))
        {
            // Risk control: the next search starts afresh.
            _guest = [];
            _mixinKey = "";
            throw Error("B 站暂时拒绝了搜索");
        }
        return data.List("result").Where(v => v.Str("bvid").Length > 0).Select(v => new BiliMatch.Video(
            v.Str("bvid"), Clean(v.Str("title")), v.Str("author"), ClockMs(v.Str("duration")), v.Long("play"), v.Str("typename"))).ToList();
    }

    /// <summary>The best audio of the part of a video that is the song.</summary>
    public async Task<BiliAudio> AudioAsync(string bvid, string title, int durationMs, int prefer = 0, CancellationToken ct = default)
    {
        await EnsureAsync(ct);
        var view = (await GetAsync("https://api.bilibili.com/x/web-interface/view", new Dictionary<string, string> { ["bvid"] = bvid }, ct: ct)).Obj("data");
        var pages = view.List("pages").Select(p => new BiliMatch.Part(p.Long("cid"), p.Str("part"), p.Int("duration") * 1000)).ToList();
        var part = pages.Count == 0 ? null : BiliMatch.PartOf(pages, view.Str("title"), title, durationMs);
        var cid = part ?? (view.Long("cid") > 0 && pages.Count <= 1 ? view.Long("cid") : throw Error("B 站视频里没有这首"));
        var dash = (await GetAsync("https://api.bilibili.com/x/player/wbi/playurl", Signed(new Dictionary<string, string>
        {
            ["bvid"] = bvid, ["cid"] = cid.ToString(System.Globalization.CultureInfo.InvariantCulture), ["fnval"] = "4048", ["fnver"] = "0", ["fourk"] = "1",
        }), ct: ct)).Obj("data").Obj("dash");
        static BiliStream? Track(JsonObject o, string? label)
        {
            var url = o.Str("baseUrl").Length > 0 ? o.Str("baseUrl") : o.Str("base_url");
            var id = o.Int("id");
            var named = id switch { 30280 => "AAC 192K", 30232 => "AAC 132K", 30216 => "AAC 64K", _ => $"AAC {o.Int("bandwidth") / 1000}K" };
            if (url.Length == 0) return null;
            var backups = ((o["backupUrl"] ?? o["backup_url"]) as JsonArray)?.Select(x => x?.GetValue<string>() ?? "").Where(x => x.Length > 0).Select(Art.Https).ToList() ?? [];
            // The "mirror" servers abroad are often out of reach from home: the others come first.
            var all = new[] { Art.Https(url) }.Concat(backups).Distinct().OrderBy(u => u.Contains("mirror", StringComparison.Ordinal) ? 1 : 0).ToList();
            return new BiliStream(id, label ?? named, o.Str("codecs"), o.Int("bandwidth"), all[0]) { Backups = all.Skip(1).ToList() };
        }
        var streams = new List<BiliStream>();
        if (Track(dash.Obj("flac").Obj("audio"), "Hi-Res 无损") is { } flac) streams.Add(flac);
        streams.AddRange(dash.Obj("dolby").List("audio").Select(a => Track(a, "杜比全景声")).OfType<BiliStream>());
        streams.AddRange(dash.List("audio").Select(a => Track(a, null)).OfType<BiliStream>());
        streams.Sort((a, b) => b.Rank.CompareTo(a.Rank));
        var pick = streams.FirstOrDefault(s => s.Id == prefer) ?? streams.FirstOrDefault() ?? throw Error("B 站没有给音频");
        return new BiliAudio(bvid, pick, streams);
    }

    public BiliAudio? Choice(string songId) => _found.TryGetValue(songId, out var f) ? f.Audio : null;

    /// <summary>A track chosen in the player for a song.</summary>
    public void Pick(string songId, int track)
    {
        _picked[songId] = track;
        if (_found.TryGetValue(songId, out var f) && f.Audio.Streams.FirstOrDefault(s => s.Id == track) is { } s)
            _found[songId] = (f.Audio with { Stream = s }, f.At);
    }

    /// <summary>The confident upload for a song: up to three searches, the best three asked for audio, the best kept.</summary>
    public async Task<BiliAudio> MatchAsync(Song song, CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct);
        try
        {
            if (_found.TryGetValue(song.Id, out var f) && DateTime.UtcNow - f.At < TimeSpan.FromMinutes(90)) return f.Audio;
            var wanted = new BiliMatch.Wanted(song.Title, song.Artist, song.DurationMs);
            var ms = song.DurationMs;
            var length = ms <= 0 ? 0 : ms < 600_000 ? 1 : ms < 1_800_000 ? 2 : ms < 3_600_000 ? 3 : 4;
            var seen = new List<BiliMatch.Video>();
            IReadOnlyList<BiliMatch.Video> ranked = [];
            Exception? last = null;
            foreach (var q in BiliMatch.Queries(wanted))
            {
                try
                {
                    var hits = await SearchAsync(q, length, ct);
                    if (hits.Count == 0 && length > 0) hits = await SearchAsync(q, 0, ct);
                    seen.AddRange(hits);
                }
                catch (NcmException e) { last = e; }
                ranked = BiliMatch.Ranked(wanted, seen);
                if (ranked.Count >= 3) break;
            }
            BiliAudio? best = null;
            foreach (var v in ranked.Take(3))
            {
                try
                {
                    var a = await AudioAsync(v.Bvid, song.Title, song.DurationMs, _picked.GetValueOrDefault(song.Id), ct);
                    if (a.Stream.Rank > (best?.Stream.Rank ?? -1)) best = a;
                }
                catch (NcmException) { }
            }
            if (best is null) throw last ?? Error("B 站没有找到这首歌");
            _found[song.Id] = (best, DateTime.UtcNow);
            return best;
        }
        finally { _gate.Release(); }
    }

    // Sign-in

    public async Task<(string Url, string Key)> QrStartAsync(CancellationToken ct = default)
    {
        var d = (await GetAsync("https://passport.bilibili.com/x/passport-login/web/qrcode/generate", ct: ct)).Obj("data");
        if (d.Str("url").Length == 0) throw Error("B 站没有给二维码");
        return (d.Str("url"), d.Str("qrcode_key"));
    }

    public async Task<QrState> QrPollAsync(string key, CancellationToken ct = default)
    {
        using var r = new HttpRequestMessage(HttpMethod.Get, "https://passport.bilibili.com/x/passport-login/web/qrcode/poll?qrcode_key=" + Enc(key));
        foreach (var (k, v) in StreamHeaders) r.Headers.TryAddWithoutValidation(k, v);
        using var resp = await Http.SendAsync(r, ct);
        var d = (JsonRead.Parse(await resp.Content.ReadAsStringAsync(ct))).Obj("data");
        if (!d.Present("code")) return QrState.Waiting;
        switch (d.Int("code"))
        {
            case 0:
                var got = CookiesOf(resp);
                // Older answers carry the cookies only in the returned address.
                var query = Uri.TryCreate(d.Str("url"), UriKind.Absolute, out var u) ? u.Query.TrimStart('?').Split('&') : [];
                foreach (var n in new[] { "SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid" })
                {
                    if (got.ContainsKey(n)) continue;
                    var item = query.FirstOrDefault(q => q.StartsWith(n + "=", StringComparison.Ordinal));
                    if (item is not null) got[n] = item[(n.Length + 1)..];
                }
                _login = got;
                _mixinKey = "";
                vault.Save(got);
                return QrState.Confirmed;
            case 86090: return QrState.Scanned;
            case 86038: return QrState.Expired;
            default: return QrState.Waiting;
        }
    }

    public async Task<BiliAccount?> AccountAsync(CancellationToken ct = default)
    {
        if (!LoggedIn) return null;
        try
        {
            var d = (await GetAsync("https://api.bilibili.com/x/web-interface/nav", ok: [0, -101], ct: ct)).Obj("data");
            // isLogin comes as true/false, not a number (read as one it was always 0: every sign-in looked signed out).
            var signed = d?["isLogin"] is System.Text.Json.Nodes.JsonValue v && (v.TryGetValue<bool>(out var b) ? b : v.TryGetValue<int>(out var n) && n == 1);
            return signed ? new BiliAccount(d.Str("uname"), Art.Https(d.Str("face")), d.Int("vipStatus") == 1) : null;
        }
        catch (NcmException) { return null; }
    }
}
