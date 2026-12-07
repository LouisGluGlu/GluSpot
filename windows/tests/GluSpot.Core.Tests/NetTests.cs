using System.Text.Json.Nodes;
using GluSpot.Core.Net;

namespace GluSpot.Core.Tests;

/// <summary>Crypto vectors are the Apple app's CoreTests (ported from Android's NcmCryptoTest).</summary>
public class NcmCryptoTests
{
    [Fact]
    public void Eapi_matches_the_other_platforms() =>
        Assert.Equal(
            "04AE33D34A93FE3EC22DA8FA305D290AB337D0FE5F36D211DE0D338CC6AA89D0CA9EDAC952AB97471C639FF084828F50E794FD12AFDE3A6A9E486FE65854C9000E496C37995220F32432DE608B7AD34EE85185CBECD0484FCE590A1C1281495A4CB86C3C3AF02FCEBD7079FC1FC1F25F",
            NcmCrypto.Eapi("/api/song/lyric/v1", """{"id":"186016","e_r":false}""")["params"]);

    [Fact]
    public void Weapi_matches_the_other_platforms()
    {
        var output = NcmCrypto.Weapi("""{"type":3,"csrf_token":""}""", "abcdefghijklmnop");
        Assert.Equal("hF6PNHJUfpyQ63BomrD9i6sXEl/V/fqlWv5Gp/XPf1samRTRnO6XuhmaZv1dEHl2", output["params"]);
        Assert.Equal(
            "d15a1683c992095d0c234c19966605c5c5964911268bbeda8cb8d08d834913e59d53b32358903a121b5fca784c1f5ae44951fd02524df58ecc98e52cc7cf8689b42c2e93ddf05b0592512d87f5960467e2f086c018849d76014d323500e30f13ef4cafbb0cf5a66731a3f1776c75ca35d0062dac70a3e33245afabcf47938487",
            output["encSecKey"]);
    }

    [Fact]
    public void Md5_hex() => Assert.Equal("900150983cd24fb0d6963f7d28e17f72", NcmCrypto.Md5Hex("abc"));

    [Fact]
    public void Random_key_is_16_base62()
    {
        var key = NcmCrypto.RandomKey();
        Assert.Equal(16, key.Length);
        Assert.All(key, c => Assert.True(char.IsAsciiLetterOrDigit(c)));
    }
}

public class NeteaseApiTests
{
    [Fact]
    public void Parses_a_cloudsearch_song()
    {
        var o = JsonNode.Parse("""
        {"id": 186016, "name": "晴天", "ar": [{"name": "周杰伦"}, {"name": "Guest"}],
         "al": {"name": "叶惠美", "picUrl": "http://p1.music.126.net/x.jpg"}, "dt": 269000,
         "privilege": {"st": 0, "pl": 320000}}
        """)!.AsObject();
        var s = NeteaseApi.ParseSong(o);
        Assert.Equal(new Song("186016", "晴天", "周杰伦 / Guest", "叶惠美", "https://p1.music.126.net/x.jpg", 269000, true), s);
    }

    [Fact]
    public void Parses_the_older_song_shape()
    {
        var o = JsonNode.Parse("""{"id": "7", "name": "A", "artists": [{"name": "B"}], "album": {"name": "C", "picUrl": "null"}, "duration": 1000}""")!.AsObject();
        var s = NeteaseApi.ParseSong(o);
        Assert.Equal("B", s.Artist);
        Assert.Equal("", s.ArtworkUrl);
        Assert.Equal(1000, s.DurationMs);
        Assert.Null(s.Playable);
    }

    [Fact]
    public void Stream_row_needs_a_url_and_marks_trials()
    {
        Assert.Null(NeteaseApi.StreamRow(JsonNode.Parse("""{"url": null}""")!.AsObject(), "exhigh"));
        var row = NeteaseApi.StreamRow(JsonNode.Parse("""{"url": "http://m.music.126.net/a.mp3", "br": 320000, "type": "mp3", "level": "", "freeTrialInfo": {"start": 0}}""")!.AsObject(), "exhigh")!;
        Assert.Equal("https://m.music.126.net/a.mp3", row.Url.ToString());
        Assert.Equal("exhigh", row.Level);
        Assert.True(row.Trial);
        var full = NeteaseApi.StreamRow(JsonNode.Parse("""{"url": "https://a/b.flac", "freeTrialInfo": null}""")!.AsObject(), "lossless")!;
        Assert.False(full.Trial);
    }

    [Theory]
    [InlineData(800, QrState.Expired)]
    [InlineData(801, QrState.Waiting)]
    [InlineData(802, QrState.Scanned)]
    [InlineData(803, QrState.Confirmed)]
    public void Qr_codes(int code, QrState state) => Assert.Equal(state, NeteaseApi.QrStateOf(code));

    [Fact]
    public void Unknown_qr_code_is_an_error() => Assert.Throws<NcmException>(() => NeteaseApi.QrStateOf(500));

    [Fact]
    public void Auth_codes_ask_for_sign_in()
    {
        var e = Assert.Throws<NcmException>(() => NeteaseApi.Ok(new JsonObject { ["code"] = 301 }));
        Assert.Equal("auth_required", e.Code);
    }

    [Fact]
    public void Art_sizes_only_netease_images()
    {
        Assert.Equal("https://p1.music.126.net/x.jpg?param=96y96", Art.Sized("https://p1.music.126.net/x.jpg", 96));
        Assert.Equal("https://other/x.jpg", Art.Sized("https://other/x.jpg", 96));
    }
}

public class NcmClientTests
{
    [Fact]
    public void Cookies_from_headers_and_login_body_are_kept_and_saved()
    {
        var vault = new MemoryCookieVault();
        using var client = new NcmClient(vault, "w", "D");
        var now = DateTimeOffset.Parse("2026-12-07T00:00:00Z");
        client.Merge(
            ["__csrf=abc; Path=/; Expires=Tue, 01 Dec 2099 00:00:00 GMT", "OLD=x; Max-Age=0", "NMTID=n1; HttpOnly"],
            "MUSIC_U=secret; Path=/; HttpOnly;MUSIC_A_T=t",
            now);
        Assert.True(client.LoggedIn);
        Assert.Equal("abc", client.Cookie("__csrf"));
        Assert.Null(client.Cookie("OLD"));
        Assert.Null(client.Cookie("Path"));
        Assert.Equal("t", client.Cookie("MUSIC_A_T"));
        Assert.Equal("secret", vault.Load()!["MUSIC_U"]);

        using var restored = new NcmClient(vault, "w", "D");
        Assert.True(restored.LoggedIn);
    }

    [Fact]
    public void Expired_cookie_deletes()
    {
        var vault = new MemoryCookieVault();
        vault.Save(new Dictionary<string, string> { ["MUSIC_U"] = "s" });
        using var client = new NcmClient(vault, "w", "D");
        client.Merge(["MUSIC_U=gone; Expires=Thu, 01 Jan 1970 00:00:00 GMT"], "", DateTimeOffset.UtcNow);
        Assert.False(client.LoggedIn);
    }

    [Fact]
    public void Clear_session_forgets_everything()
    {
        var vault = new MemoryCookieVault();
        vault.Save(new Dictionary<string, string> { ["MUSIC_U"] = "s" });
        using var client = new NcmClient(vault, "w", "D");
        client.ClearSession();
        Assert.False(client.LoggedIn);
        Assert.Null(vault.Load());
    }

    [Fact]
    public void Form_encoding_matches_the_swift_allowed_set() =>
        Assert.Equal("a.b-c*_d%20%2B%2F%E6%99%B4", NcmClient.Enc("a.b-c*_d +/晴"));

    [Fact]
    public async Task Request_posts_an_encrypted_form_to_the_right_endpoint()
    {
        var handler = new RecordingHandler("""{"code":200,"result":{"songs":[{"id":1,"name":"x","ar":[],"al":{}}]}}""");
        using var client = new NcmClient(new MemoryCookieVault(), "w", "D", handler);
        var songs = await new NeteaseApi(client).SearchAsync("晴天");
        Assert.Single(songs);
        Assert.Equal("https://interfacepc.music.163.com/eapi/cloudsearch/pc", handler.Url);
        Assert.StartsWith("params=", handler.Body);
        Assert.Contains("NeteaseMusic", handler.UserAgent);
    }

    [Fact]
    public async Task Weapi_goes_to_music_163()
    {
        var handler = new RecordingHandler("""{"code":200,"profile":{"userId":5,"nickname":"n","avatarUrl":"http://a"}}""");
        using var client = new NcmClient(new MemoryCookieVault(), "w", "D", handler);
        var account = await new NeteaseApi(client).AccountAsync();
        Assert.Equal(new Account("5", "n", "https://a"), account);
        Assert.Equal("https://music.163.com/weapi/w/nuser/account/get", handler.Url);
        Assert.Contains("encSecKey=", handler.Body);
    }

    [Fact]
    public async Task Garbage_answer_is_a_clear_error()
    {
        using var client = new NcmClient(new MemoryCookieVault(), "w", "D", new RecordingHandler("<html>"));
        var e = await Assert.ThrowsAsync<NcmException>(() => new NeteaseApi(client).SearchAsync("x"));
        Assert.Equal("invalid_response", e.Code);
    }

    private sealed class RecordingHandler(string answer) : HttpMessageHandler
    {
        public string Url = "", Body = "", UserAgent = "";

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Url = request.RequestUri!.ToString();
            Body = await request.Content!.ReadAsStringAsync(ct);
            UserAgent = request.Headers.UserAgent.ToString();
            return new HttpResponseMessage(System.Net.HttpStatusCode.OK) { Content = new StringContent(answer) };
        }
    }
}

public class JsonReadTests
{
    [Fact]
    public void Repeated_keys_take_the_last_value()
    {
        var body = JsonRead.Parse("""{"recommend": [{"id": 1, "creator": {"n": "a"}, "name": "P", "creator": {"n": "b"}}], "x": null}""");
        var row = body.List("recommend").Single();
        Assert.Equal("1", row.Str("id"));
        Assert.Equal("P", row.Str("name"));
        Assert.Equal("b", row.Obj("creator").Str("n"));
        Assert.False(body.Present("x"));
    }

    [Fact]
    public void Bad_text_is_a_json_exception() =>
        Assert.ThrowsAny<System.Text.Json.JsonException>(() => JsonRead.Parse("{oops"));
}
