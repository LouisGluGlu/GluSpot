using System.Globalization;

namespace GluSpot.App;

/// <summary>Small text helpers for x:Bind function bindings.</summary>
public static class Format
{
    public static string Duration(int ms)
    {
        if (ms <= 0) return "";
        var t = TimeSpan.FromMilliseconds(ms);
        return t.TotalHours >= 1
            ? t.ToString(@"h\:mm\:ss", CultureInfo.InvariantCulture)
            : t.ToString(@"m\:ss", CultureInfo.InvariantCulture);
    }

    public static string Subtitle(string artist, string album) =>
        string.IsNullOrEmpty(album) ? artist : string.IsNullOrEmpty(artist) ? album : $"{artist} · {album}";
}
