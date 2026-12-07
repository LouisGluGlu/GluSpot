namespace GluSpot.Core.Island;

/// <summary>How see-through the bar next to the island is (island spec § 6.2).</summary>
public enum BarTransparency { Clear, Translucent, Solid }

public readonly record struct BarMaterial(BarTransparency Kind, double Alpha, byte R, byte G, byte B);

/// <summary>Compares the bar beside the island (inside) with the screen just outside the bar at the same spans:
/// nearly equal means the bar lets the desktop through (TranslucentTB Clear, a 0 % MyFinder, E2's empty strip).
/// The result is only a suggestion: the user's saved choice decides (decision 5, as Mac's 模拟刘海).</summary>
public static class MaterialClassifier
{
    /// <param name="inside">RGB triples sampled inside the bar beside the island.</param>
    /// <param name="outside">The same count of RGB triples just outside the bar, same x spans.</param>
    public static BarMaterial Classify(ReadOnlySpan<byte> inside, ReadOnlySpan<byte> outside)
    {
        var n = Math.Min(inside.Length, outside.Length) / 3;
        if (n == 0) return new BarMaterial(BarTransparency.Solid, 0.9, 0, 0, 0);
        double delta = 0;
        for (var i = 0; i < n * 3; i++) delta += Math.Abs(inside[i] - outside[i]);
        delta /= n * 3;
        var (r, g, b) = (Median(inside, 0, n), Median(inside, 1, n), Median(inside, 2, n));
        var variance = Spread(inside, n);
        if (delta <= 6.0) return new BarMaterial(BarTransparency.Clear, 0, r, g, b);
        if (delta <= 28.0 && variance > 4.0)
            return new BarMaterial(BarTransparency.Translucent, 0.35 + (0.78 - 0.35) * (delta - 6.0) / 22.0, r, g, b);
        return new BarMaterial(BarTransparency.Solid, Math.Min(0.95, 0.85 + 0.10 * Math.Clamp((delta - 28.0) / 60.0, 0, 1)), r, g, b);
    }

    private static byte Median(ReadOnlySpan<byte> px, int channel, int n)
    {
        var v = new byte[n];
        for (var i = 0; i < n; i++) v[i] = px[i * 3 + channel];
        Array.Sort(v);
        return v[n / 2];
    }

    /// <summary>Mean absolute deviation of luma: a uniform interior reads as an opaque bar.</summary>
    private static double Spread(ReadOnlySpan<byte> px, int n)
    {
        var l = new double[n];
        for (var i = 0; i < n; i++) l[i] = 0.2126 * px[i * 3] + 0.7152 * px[i * 3 + 1] + 0.0722 * px[i * 3 + 2];
        var mean = l.Average();
        return l.Average(x => Math.Abs(x - mean));
    }
}
