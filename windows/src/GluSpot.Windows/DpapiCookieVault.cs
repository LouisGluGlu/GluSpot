using System.Security.Cryptography;
using System.Text.Json;
using GluSpot.Core.Net;

namespace GluSpot.Windows;

/// <summary>Keeps the NetEase session in a file encrypted for the current Windows user (DPAPI), so
/// another account on the machine, or a copied file, cannot read it.</summary>
public sealed class DpapiCookieVault(string path) : ICookieVault
{
    private static readonly byte[] Entropy = "GluSpot.netease.v6"u8.ToArray();

    public IDictionary<string, string>? Load()
    {
        try
        {
            if (!File.Exists(path)) return null;
            var plain = ProtectedData.Unprotect(File.ReadAllBytes(path), Entropy, DataProtectionScope.CurrentUser);
            return JsonSerializer.Deserialize<Dictionary<string, string>>(plain);
        }
        catch (Exception e) when (e is CryptographicException or JsonException or IOException)
        {
            // Unreadable (another user, damaged): sign in again rather than fail to start.
            return null;
        }
    }

    public void Save(IReadOnlyDictionary<string, string> cookies)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var data = ProtectedData.Protect(JsonSerializer.SerializeToUtf8Bytes(cookies), Entropy, DataProtectionScope.CurrentUser);
        var temp = path + ".tmp";
        File.WriteAllBytes(temp, data);
        File.Move(temp, path, overwrite: true);
    }

    public void Clear()
    {
        try { File.Delete(path); } catch (IOException) { }
    }
}
