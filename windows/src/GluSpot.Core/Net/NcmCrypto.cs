using System.Numerics;
using System.Security.Cryptography;
using System.Text;

namespace GluSpot.Core.Net;

/// <summary>NetEase request encryption (weapi and eapi). Port of <c>apple/GluSpot/Net/NcmCrypto.swift</c>;
/// the tests use the same vectors as the Apple and Android apps.</summary>
public static class NcmCrypto
{
    private const string Iv = "0102030405060708";
    private const string PresetKey = "0CoJUm6Qyw8W8jud";
    private const string EapiKey = "e82ckenh8dichen8";

    // The service's 1024-bit public key, as the Swift code carries it (SubjectPublicKeyInfo). It is
    // applied as raw RSA, with no padding, which is what the service expects.
    private const string PublicKey = "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDgtQn2JZ34ZC28NWYpAUd98iZ37BUrX/aKzmFbt7clFSs6sXqHauqKWqdtLkF2KexO40H1YTX8z2lSgBBOAxLsvaklV8k4cBFK9snQXE9/DDaFt6Rr7iVZMldczhC0JNgTz+SHXT6CBHuX3e9SdB1Ua44oncaTWz7OBGLbCiK45wIDAQAB";

    private static readonly (BigInteger Modulus, BigInteger Exponent) Rsa = ReadKey();

    private static (BigInteger, BigInteger) ReadKey()
    {
        using var rsa = RSA.Create();
        rsa.ImportSubjectPublicKeyInfo(Convert.FromBase64String(PublicKey), out _);
        var p = rsa.ExportParameters(false);
        return (new BigInteger(p.Modulus, isUnsigned: true, isBigEndian: true),
                new BigInteger(p.Exponent, isUnsigned: true, isBigEndian: true));
    }

    public static byte[] Aes(byte[] input, string key, string? iv)
    {
        using var aes = System.Security.Cryptography.Aes.Create();
        aes.Key = Encoding.UTF8.GetBytes(key);
        return iv is null
            ? aes.EncryptEcb(input, PaddingMode.PKCS7)
            : aes.EncryptCbc(input, Encoding.UTF8.GetBytes(iv), PaddingMode.PKCS7);
    }

    private static string CbcBase64(string text, string key) =>
        Convert.ToBase64String(Aes(Encoding.UTF8.GetBytes(text), key, Iv));

    public static string RsaNoPadding(string text)
    {
        var raw = Encoding.UTF8.GetBytes(text);
        var value = new BigInteger(raw, isUnsigned: true, isBigEndian: true);
        var encrypted = BigInteger.ModPow(value, Rsa.Exponent, Rsa.Modulus).ToByteArray(isUnsigned: true, isBigEndian: true);
        var block = new byte[128];
        encrypted.CopyTo(block, block.Length - encrypted.Length);
        return Hex(block);
    }

    public static IReadOnlyDictionary<string, string> Weapi(string json, string? secretKey = null)
    {
        secretKey ??= RandomKey();
        var reversed = new string(secretKey.Reverse().ToArray());
        return new Dictionary<string, string>
        {
            ["params"] = CbcBase64(CbcBase64(json, PresetKey), secretKey),
            ["encSecKey"] = RsaNoPadding(reversed),
        };
    }

    public static IReadOnlyDictionary<string, string> Eapi(string uri, string json)
    {
        var digest = Md5Hex($"nobody{uri}use{json}md5forencrypt");
        var data = $"{uri}-36cd479b6b5-{json}-36cd479b6b5-{digest}";
        return new Dictionary<string, string>
        {
            ["params"] = Hex(Aes(Encoding.UTF8.GetBytes(data), EapiKey, null)).ToUpperInvariant(),
        };
    }

    private const string Base62 = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";

    public static string RandomKey() =>
        new(Enumerable.Range(0, 16).Select(_ => Base62[RandomNumberGenerator.GetInt32(Base62.Length)]).ToArray());

    public static string RandomHex(int byteCount) => Hex(RandomNumberGenerator.GetBytes(byteCount));

    /// <summary>The service's signature scheme is MD5; it protects nothing here.</summary>
    public static string Md5Hex(string text) => Hex(MD5.HashData(Encoding.UTF8.GetBytes(text)));

    public static string Hex(byte[] data) => Convert.ToHexStringLower(data);
}
