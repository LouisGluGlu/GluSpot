namespace GluSpot.Core.Colors;

/// <summary>灵动背景's colours and drifting shapes; a port of <c>Ambient</c> in <c>apple/GluSpot/Sea/Ambient.swift</c>
/// (Android BlobBackground.kt).</summary>
public static class Ambient
{
    public const int MaxColors = 6;
    public const double MaxLuminance = 0.265;
    public const double Intensity = 0.74;

    public readonly record struct Blob(Rgb Color, double Strength);

    public static List<Blob> Blobs(IReadOnlyList<Swatch> pool, bool dark) =>
        pool.OrderByDescending(s => s.Share).Take(MaxColors - 1)
            .Select(s => new Blob(dark ? AmbientColor(s.Color) : Lighten(s.Color), Math.Min(1, Math.Max(0.18, Math.Sqrt(s.Share / 0.08)))))
            .ToList();

    private static Rgb Lighten(Rgb c) => c.Hue < 0 ? new Rgb(0.86, 0.86, 0.86) : Rgb.Hsv(c.Hue, Math.Min(0.65, c.Saturation * 0.75), 0.92);

    public static Rgb AmbientColor(Rgb c)
    {
        double v = c.Value, spread = v - Math.Min(c.R, Math.Min(c.G, c.B));
        if (c.Hue < 0 || c.Saturation * 255 < 35 || spread * 255 < 12)
        {
            var level = (31 + 109 * Math.Pow(v, 0.85)) / 255;
            return new Rgb(level, level, level);
        }
        var color = Rgb.Hsv(c.Hue, c.Saturation, Math.Min(220, 80 + v * 255 * 0.55) / 255);
        var original = Bounded(color, MaxLuminance);
        var soften = Smooth((c.Saturation * 255 - 180) / 60) * Smooth((v * 255 - 64) / 96);
        if (soften <= 0) return original;
        var softened = Rgb.Hsv(c.Hue, c.Saturation * (1 - 0.34 * soften), color.Value * (1 - 0.16 * soften));
        return Bounded(softened, Math.Min(MaxLuminance, Rgb.Luminance(original) * (1 - 0.16 * soften)));
    }

    private static double Smooth(double v)
    {
        var x = Math.Clamp(v, 0, 1);
        return x * x * (3 - 2 * x);
    }

    private static Rgb Bounded(Rgb c, double most)
    {
        if (Rgb.Luminance(c) <= most) return c;
        double lo = 0, hi = 1;
        for (var i = 0; i < 12; i++)
        {
            var f = (lo + hi) / 2;
            if (Rgb.Luminance(new Rgb(c.R * f, c.G * f, c.B * f)) > most) hi = f; else lo = f;
        }
        return new Rgb(c.R * lo, c.G * lo, c.B * lo);
    }

    /// <summary>The closed contour of one blob at <paramref name="t"/> seconds: ten points, to be joined by cubics
    /// (Ambient.contour on the Mac).</summary>
    public static (double X, double Y)[] Contour(double width, double height, int index, double t, double strength)
    {
        double i = index, phase = 0.90 + i * 1.91;
        var cx = 0.50 + 0.72 * Math.Sin(t * (0.16 + i * 0.009) + phase);
        var cy = 0.56 + 0.76 * Math.Cos(t * (0.14 + i * 0.011) + phase * 1.45);
        var rx = width * (0.35 + 0.085 * Math.Sin(t * 0.19 + phase)) * strength;
        var ry = height * (0.30 + 0.10 * Math.Cos(t * 0.17 + phase)) * strength;
        var turn = phase * 0.39 + t * 0.16 + 0.25 * Math.Sin(t * 0.11 + phase);
        double ct = Math.Cos(turn), st = Math.Sin(turn);
        var p = new (double X, double Y)[10];
        for (var v = 0; v < 10; v++)
        {
            var a = v * 2 * Math.PI / 10;
            var shape = 1 + 0.17 * Math.Sin(a * 3 + phase + t * 0.19) + 0.12 * Math.Cos(a * 2 - phase + t * 0.13) + 0.06 * Math.Sin(a * 5 + phase * 0.5 - t * 0.11);
            double x = rx * shape * Math.Cos(a), y = ry * shape * Math.Sin(a);
            p[v] = (width * cx + x * ct - y * st, height * cy + x * st + y * ct);
        }
        return p;
    }

    /// <summary>One blob at <paramref name="t"/> seconds: its centre, radii and turn (radians), the parameters
    /// of the Apple app's ten-point contour without the small wobble of its edge.</summary>
    public static (double X, double Y, double Rx, double Ry, double Turn) Shape(double width, double height, int index, double t, double strength)
    {
        double i = index, phase = 0.90 + i * 1.91;
        var cx = 0.50 + 0.72 * Math.Sin(t * (0.16 + i * 0.009) + phase);
        var cy = 0.56 + 0.76 * Math.Cos(t * (0.14 + i * 0.011) + phase * 1.45);
        var rx = width * (0.35 + 0.085 * Math.Sin(t * 0.19 + phase)) * strength;
        var ry = height * (0.30 + 0.10 * Math.Cos(t * 0.17 + phase)) * strength;
        var turn = phase * 0.39 + t * 0.16 + 0.25 * Math.Sin(t * 0.11 + phase);
        return (width * cx, height * cy, rx, ry, turn);
    }
}
