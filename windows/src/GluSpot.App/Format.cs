using System.Globalization;
using GluSpot.Core.Net;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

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

    /// <summary>A cover fetched at about <paramref name="px"/> and decoded no larger.</summary>
    public static ImageSource? Cover(string url, int px) =>
        Uri.TryCreate(Art.Sized(url, px), UriKind.Absolute, out var u) ? new BitmapImage(u) { DecodePixelWidth = px } : null;

    /// <summary>m:ss for the player's clock.</summary>
    public static string Clock(TimeSpan t)
    {
        if (t < TimeSpan.Zero) t = TimeSpan.Zero;
        return t.TotalHours >= 1 ? t.ToString(@"h\:mm\:ss", CultureInfo.InvariantCulture) : t.ToString(@"m\:ss", CultureInfo.InvariantCulture);
    }
}
