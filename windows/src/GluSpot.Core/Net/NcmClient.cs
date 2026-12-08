using System.Net;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace GluSpot.Core.Net;

/// <summary>Keeps the NetEase session cookies between runs. The Windows app stores them encrypted
/// for the current user; tests keep them in memory.</summary>
public interface ICookieVault
{
    IDictionary<string, string>? Load();
    void Save(IReadOnlyDictionary<string, string> cookies);
    void Clear();
}

public sealed class MemoryCookieVault : ICookieVault
{
    private Dictionary<string, string>? _saved;
    public IDictionary<string, string>? Load() => _saved is null ? null : new Dictionary<string, string>(_saved);
    public void Save(IReadOnlyDictionary<string, string> cookies) => _saved = new(cookies);
    public void Clear() => _saved = null;
}

/// <summary>Request layer, a port of <c>apple/GluSpot/Net/NcmClient.swift</c>. Cookies are managed by
/// hand so the session can be stored and restored as one set.</summary>
public sealed class NcmClient : IDisposable
{
    public enum Crypto { Weapi, Eapi }

    private const string Domain = "https://music.163.com";
    private const string EapiDomain = "https://interfacepc.music.163.com";
    private const string UaWeapi = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36 Edg/124.0.0.0";
    private const string UaEapi = "NeteaseMusic 9.0.90/5038 (iPhone; iOS 16.2; zh_CN)";

    internal static readonly JsonSerializerOptions JsonOut = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    private static readonly HashSet<string> CookieAttributes =
        new(["expires", "max-age", "domain", "path", "secure", "httponly", "samesite"], StringComparer.OrdinalIgnoreCase);

    private readonly HttpClient _http;
    private readonly ICookieVault _vault;
    private readonly Dictionary<string, string> _jar;
    private readonly string _wnmcid;
    private readonly string _deviceId;
    private readonly Lock _lock = new();

    /// <param name="wnmcid">Stable per install; null makes a new one.</param>
    /// <param name="deviceId">Stable per install; null makes a new one.</param>
    public NcmClient(ICookieVault vault, string? wnmcid, string? deviceId, HttpMessageHandler? handler = null)
    {
        _vault = vault;
        _jar = vault.Load() is { } saved ? new Dictionary<string, string>(saved) : [];
        _wnmcid = wnmcid ?? NewWnmcid();
        _deviceId = deviceId ?? NcmCrypto.RandomHex(16).ToUpperInvariant();
        _http = new HttpClient(handler ?? new SocketsHttpHandler { UseCookies = false, AutomaticDecompression = DecompressionMethods.All })
        {
            Timeout = TimeSpan.FromSeconds(12),
        };
    }

    public string Wnmcid => _wnmcid;
    public string DeviceId => _deviceId;

    public static string NewWnmcid()
    {
        const string letters = "abcdefghijklmnopqrstuvwxyz";
        var prefix = new string(Enumerable.Range(0, 6).Select(_ => letters[Random.Shared.Next(letters.Length)]).ToArray());
        return $"{prefix}.{DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()}.01.0";
    }

    public bool LoggedIn { get { lock (_lock) return !string.IsNullOrEmpty(_jar.GetValueOrDefault("MUSIC_U")); } }

    public void ClearSession()
    {
        lock (_lock) _jar.Clear();
        _vault.Clear();
    }

    private Dictionary<string, string> Processed(Crypto crypto)
    {
        Dictionary<string, string> c;
        lock (_lock) c = new(_jar);
        var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        var nuid = c.GetValueOrDefault("_ntes_nuid") ?? NcmCrypto.RandomHex(32);
        c["__remember_me"] = "true";
        c["ntes_kaola_ad"] = "1";
        c["_ntes_nuid"] = nuid;
        var defaults = new Dictionary<string, string>
        {
            ["_ntes_nnid"] = $"{nuid},{now}", ["WNMCID"] = _wnmcid, ["WEVNSM"] = "1.0.0",
            ["osver"] = "Microsoft-Windows-10-Professional-build-19045-64bit",
            ["deviceId"] = _deviceId, ["os"] = "pc", ["channel"] = "netease", ["appver"] = "3.1.17.204416",
        };
        foreach (var (k, v) in defaults) c.TryAdd(k, v);
        if (!c.ContainsKey("NMTID") && crypto == Crypto.Weapi) c["NMTID"] = "00O" + NcmCrypto.RandomHex(19);
        if (string.IsNullOrEmpty(c.GetValueOrDefault("MUSIC_U"))) c.TryAdd("MUSIC_A", "");
        return c;
    }

    /// <summary>One request; <paramref name="uri"/> starts with /api/. Returns the decoded body.</summary>
    public async Task<JsonObject> RequestAsync(string uri, JsonObject? payload = null, Crypto crypto = Crypto.Eapi, CancellationToken ct = default,
        IReadOnlyDictionary<string, string>? cookies = null, string? domain = null)
    {
        var cookie = Processed(crypto);
        // A call that must look like another client (私人 DJ: the Android app's profile) overrides these.
        if (cookies is not null) foreach (var (k, v) in cookies) cookie[k] = v;
        var csrf = cookie.GetValueOrDefault("__csrf") ?? "";
        var data = payload?.DeepClone().AsObject() ?? [];
        data["e_r"] = false;
        IReadOnlyDictionary<string, string> form;
        Dictionary<string, string> headers;
        string url;
        if (crypto == Crypto.Weapi)
        {
            data["csrf_token"] = csrf;
            headers = new() { ["Referer"] = Domain, ["User-Agent"] = UaWeapi, ["Cookie"] = CookieText(cookie) };
            form = NcmCrypto.Weapi(data.ToJsonString(JsonOut));
            url = Domain + "/weapi/" + uri[5..];
        }
        else
        {
            var now = DateTimeOffset.UtcNow;
            var h = new Dictionary<string, string>
            {
                ["osver"] = cookie.GetValueOrDefault("osver") ?? "", ["deviceId"] = cookie.GetValueOrDefault("deviceId") ?? "",
                ["os"] = cookie.GetValueOrDefault("os") ?? "", ["appver"] = cookie.GetValueOrDefault("appver") ?? "",
                ["versioncode"] = cookie.GetValueOrDefault("versioncode") ?? "140",
                ["mobilename"] = cookie.GetValueOrDefault("mobilename") ?? "",
                ["buildver"] = cookie.GetValueOrDefault("buildver") ?? now.ToUnixTimeSeconds().ToString(System.Globalization.CultureInfo.InvariantCulture),
                ["resolution"] = cookie.GetValueOrDefault("resolution") ?? "1920x1080", ["__csrf"] = csrf,
                ["channel"] = cookie.GetValueOrDefault("channel") ?? "",
                ["requestId"] = $"{now.ToUnixTimeMilliseconds()}_{Random.Shared.Next(0, 1000):D4}",
            };
            foreach (var k in new[] { "MUSIC_U", "MUSIC_A", "NMTID" })
            {
                if (cookie.TryGetValue(k, out var v)) h[k] = v;
            }
            var header = new JsonObject();
            foreach (var (k, v) in h) header[k] = v;
            data["header"] = header;
            headers = new() { ["User-Agent"] = UaEapi, ["Cookie"] = CookieText(h) };
            form = NcmCrypto.Eapi(uri, data.ToJsonString(JsonOut));
            url = (domain ?? EapiDomain) + "/eapi/" + uri[5..];
        }
        return await PostAsync(url, form, headers, keepCookies: true, ct).ConfigureAwait(false);
    }

    /// <summary>A plain unsigned form POST.</summary>
    public Task<JsonObject> PlainPostAsync(string url, IReadOnlyDictionary<string, string> form, CancellationToken ct = default) =>
        PostAsync(url, form, new()
        {
            ["Referer"] = "https://music.163.com/", ["Origin"] = "https://music.163.com", ["User-Agent"] = "Mozilla/5.0",
        }, keepCookies: false, ct);

    private async Task<JsonObject> PostAsync(string url, IReadOnlyDictionary<string, string> form, Dictionary<string, string> headers, bool keepCookies, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, url)
        {
            Content = new StringContent(string.Join("&", form.Select(kv => Enc(kv.Key) + "=" + Enc(kv.Value))), Encoding.UTF8, "application/x-www-form-urlencoded"),
        };
        foreach (var (k, v) in headers) request.Headers.TryAddWithoutValidation(k, v);
        HttpResponseMessage response;
        try
        {
            response = await _http.SendAsync(request, ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException)
        {
            throw new NcmException("network", "网络连接失败");
        }
        using (response)
        {
            var text = await response.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            JsonObject? body;
            try { body = JsonRead.Parse(text) as JsonObject; }
            catch (JsonException) { body = null; }
            if (body is null) throw new NcmException("invalid_response", "音乐服务返回了无法识别的数据");
            if (keepCookies)
            {
                var setCookies = response.Headers.TryGetValues("Set-Cookie", out var values) ? values : [];
                Merge(setCookies, body.Str("cookie"), DateTimeOffset.UtcNow);
            }
            return body;
        }
    }

    /// <summary>Takes in the response's cookies, and the session a login answer carries in its body.</summary>
    internal void Merge(IEnumerable<string> setCookieHeaders, string bodyCookie, DateTimeOffset now)
    {
        bool changed = false;
        lock (_lock)
        {
            var before = new Dictionary<string, string>(_jar);
            foreach (var header in setCookieHeaders)
            {
                var parts = header.Split(';');
                var eq = parts[0].IndexOf('=');
                if (eq <= 0) continue;
                var name = parts[0][..eq].Trim();
                var value = parts[0][(eq + 1)..].Trim();
                foreach (var attribute in parts.Skip(1))
                {
                    var kv = attribute.Split('=', 2);
                    var key = kv[0].Trim();
                    var arg = kv.Length > 1 ? kv[1].Trim() : "";
                    if (key.Equals("max-age", StringComparison.OrdinalIgnoreCase) && long.TryParse(arg, out var age) && age <= 0) value = "";
                    if (key.Equals("expires", StringComparison.OrdinalIgnoreCase)
                        && DateTimeOffset.TryParse(arg, System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AssumeUniversal, out var expires)
                        && expires < now) value = "";
                }
                SetCookie(name, value);
            }
            if (bodyCookie.Contains("MUSIC_U=", StringComparison.Ordinal))
            {
                foreach (var part in bodyCookie.Split(';'))
                {
                    var kv = part.Trim();
                    var eq = kv.IndexOf('=');
                    if (eq <= 0) continue;
                    var name = kv[..eq];
                    if (CookieAttributes.Contains(name)) continue;
                    SetCookie(name, kv[(eq + 1)..]);
                }
            }
            changed = before.Count != _jar.Count || before.Any(kv => _jar.GetValueOrDefault(kv.Key) != kv.Value);
        }
        if (changed)
        {
            Dictionary<string, string> snapshot;
            lock (_lock) snapshot = new(_jar);
            _vault.Save(snapshot);
        }
    }

    internal string? Cookie(string name) { lock (_lock) return _jar.GetValueOrDefault(name); }

    private void SetCookie(string name, string value)
    {
        if (value.Length == 0 || value == "deleted") _jar.Remove(name);
        else _jar[name] = value;
    }

    // Percent-encodes everything but A-Z a-z 0-9 . - * _ (the Swift client's allowed set).
    internal static string Enc(string s)
    {
        var sb = new StringBuilder();
        foreach (var b in Encoding.UTF8.GetBytes(s))
        {
            var c = (char)b;
            if (c is >= 'a' and <= 'z' or >= 'A' and <= 'Z' or >= '0' and <= '9' or '.' or '-' or '*' or '_') sb.Append(c);
            else sb.Append('%').Append(b.ToString("X2", System.Globalization.CultureInfo.InvariantCulture));
        }
        return sb.ToString();
    }

    private static string CookieText(Dictionary<string, string> c) => string.Join("; ", c.Select(kv => Enc(kv.Key) + "=" + Enc(kv.Value)));

    public void Dispose() => _http.Dispose();
}
