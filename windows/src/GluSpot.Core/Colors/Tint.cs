namespace GluSpot.Core.Colors;

/// <summary>Theme colours taken from the cover; a port of <c>Tint</c> in <c>apple/GluSpot/Sea/Ambient.swift</c>
/// (Android Theme.kt).</summary>
public static class Tint
{
    /// <summary>纯色's default mix (the Apple app's <c>solidMix</c>).</summary>
    public const double DefaultSolidMix = 0.4;

    /// <summary>The colour with the theme's black (dark) or white (light) mixed in, white words on black-mixed
    /// and black words on white-mixed. If those words would not read (4.5:1), a little more is mixed in.</summary>
    public static Rgb SolidSurface(Rgb c, bool dark, double mix)
    {
        var toward = dark ? Rgb.Black : Rgb.White;
        var words = dark ? Rgb.White : Rgb.Black;
        var m = Math.Clamp(mix, 0, 1);
        var output = c.Mixed(toward, m);
        while (Rgb.Contrast(output, words) < 4.5 && m < 0.95)
        {
            m += 0.03;
            output = c.Mixed(toward, m);
        }
        return output;
    }

    public static (double H, double S, double L) Hsl(Rgb c)
    {
        double d = c.Value - Math.Min(c.R, Math.Min(c.G, c.B)), l = c.Lightness;
        return (Math.Max(0, c.Hue), d <= 1e-6 ? 0 : Math.Min(1, d / (1 - Math.Abs(2 * l - 1))), l);
    }

    /// <summary>Palette's vibrant swatch, else the dominant one.</summary>
    public static Rgb? Album(IReadOnlyList<Swatch> pool)
    {
        if (pool.Count == 0) return null;
        var top = pool.MaxBy(s => s.Share);
        Rgb? Pick(double lo, double target, double hi, Rgb? used)
        {
            double Score(Swatch s)
            {
                var v = Hsl(s.Color);
                return 0.24 * v.S + 0.52 * (1 - Math.Abs(v.L - target)) + 0.24 * s.Share / Math.Max(1e-9, top.Share);
            }
            var fit = pool.Where(s => { var v = Hsl(s.Color); return v.S >= 0.35 && v.L >= lo && v.L <= hi && s.Color != used; }).ToList();
            return fit.Count == 0 ? null : fit.MaxBy(Score).Color;
        }
        // Palette gives LIGHT_VIBRANT its pick first, and no colour is used twice.
        return Pick(0.3, 0.5, 0.7, Pick(0.55, 0.74, 1, null)) ?? top.Color;
    }
}
