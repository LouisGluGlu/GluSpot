using System.Runtime.InteropServices;

namespace GluSpot.App;

/// <summary>Traditional to Simplified Chinese with Windows' own table (LCMapStringEx), for names compared across
/// platforms (Hans.of on the Mac).</summary>
internal static class Chinese
{
    private const uint LCMAP_SIMPLIFIED_CHINESE = 0x02000000;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern int LCMapStringEx(string locale, uint flags, string source, int sourceLength, [Out] char[]? destination, int destinationLength, nint version, nint reserved, nint sortHandle);

    public static string Simplified(string s)
    {
        if (string.IsNullOrEmpty(s)) return s;
        var n = LCMapStringEx("zh-CN", LCMAP_SIMPLIFIED_CHINESE, s, s.Length, null, 0, 0, 0, 0);
        if (n <= 0) return s;
        var buffer = new char[n];
        n = LCMapStringEx("zh-CN", LCMAP_SIMPLIFIED_CHINESE, s, s.Length, buffer, n, 0, 0, 0);
        return n <= 0 ? s : new string(buffer, 0, n);
    }
}
