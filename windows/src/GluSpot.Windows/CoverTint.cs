using GluSpot.Core.Colors;
using GluSpot.Core.Net;
using global::Windows.Graphics.Imaging;
using global::Windows.Storage.Streams;

namespace GluSpot.Windows;

/// <summary>A cover's album colour: fetched small, scaled to about 112 × 112 without filtering (as Android's
/// Palette does), then the shared palette rules (<see cref="CoverPalette"/>, <see cref="Tint.Album"/>).</summary>
public static class CoverTint
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(10) };
    private static readonly Dictionary<string, Rgb?> Found = [];

    public static async Task<Rgb?> AlbumAsync(string artworkUrl, CancellationToken ct)
    {
        if (string.IsNullOrEmpty(artworkUrl)) return null;
        lock (Found) if (Found.TryGetValue(artworkUrl, out var known)) return known;
        try
        {
            var bytes = await Http.GetByteArrayAsync(Art.Sized(artworkUrl, 120), ct);
            using var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
            {
                writer.WriteBytes(bytes);
                await writer.StoreAsync();
            }
            var decoder = await BitmapDecoder.CreateAsync(stream);
            var scale = Math.Min(1, Math.Sqrt(112.0 * 112.0 / (decoder.PixelWidth * (double)decoder.PixelHeight)));
            var transform = new BitmapTransform
            {
                ScaledWidth = (uint)Math.Ceiling(decoder.PixelWidth * scale),
                ScaledHeight = (uint)Math.Ceiling(decoder.PixelHeight * scale),
                InterpolationMode = BitmapInterpolationMode.NearestNeighbor,
            };
            var data = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, transform,
                ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.ColorManageToSRgb);
            var color = Tint.Album(CoverPalette.Swatches(data.DetachPixelData(), bgra: true, maxColors: 12));
            lock (Found) Found[artworkUrl] = color;
            return color;
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or IOException or ArgumentException
                                       or System.Runtime.InteropServices.COMException)
        {
            return null;
        }
    }
}
