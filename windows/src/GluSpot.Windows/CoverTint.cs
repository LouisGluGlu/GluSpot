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
    private static readonly Dictionary<string, (IReadOnlyList<Swatch> Pool, Rgb? Album)> Found = [];

    /// <summary>The cover's colour pool (16 colours, 灵动 and 颜色二) and its album colour (12, 颜色一).</summary>
    public static async Task<(IReadOnlyList<Swatch> Pool, Rgb? Album)> ColoursAsync(string artworkUrl, CancellationToken ct)
    {
        if (string.IsNullOrEmpty(artworkUrl)) return ([], null);
        lock (Found) if (Found.TryGetValue(artworkUrl, out var known)) return known;
        try
        {
            // Another player's cover (跟随其他播放器) is a file of ours.
            var bytes = artworkUrl.StartsWith("file:", StringComparison.OrdinalIgnoreCase)
                ? await File.ReadAllBytesAsync(new Uri(artworkUrl).LocalPath, ct)
                : await Http.GetByteArrayAsync(Art.Sized(artworkUrl, 200), ct);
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
            var pixels = data.DetachPixelData();
            var result = ((IReadOnlyList<Swatch>)CoverPalette.Swatches(pixels, bgra: true),
                Tint.Album(CoverPalette.Swatches(pixels, bgra: true, maxColors: 12)));
            lock (Found) Found[artworkUrl] = result;
            return result;
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or IOException or ArgumentException
                                       or System.Runtime.InteropServices.COMException)
        {
            return ([], null);
        }
    }
}
