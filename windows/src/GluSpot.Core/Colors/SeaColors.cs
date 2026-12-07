namespace GluSpot.Core.Colors;

/// <summary>颜色二 for 随副歌变色; a port of <c>SeaColors</c> in <c>apple/GluSpot/Sea/SeaColors.swift</c>.</summary>
public static class SeaColors
{
    /// <summary>随副歌变色's most black or white, so both colours stay colours.</summary>
    public const double SeaMixMost = 0.4;

    /// <summary>Next to 颜色一 (the 纯色 colour), the cover's next most vivid or characteristic colour that is
    /// clearly another colour, else a partner (neighbour or contrast) of 颜色一.</summary>
    public static Rgb Second(Rgb first, IReadOnlyList<Swatch> pool)
    {
        var coloured = pool.Where(s => s.Color.Hue >= 0 && s.Color.Saturation >= 0.15 && s.Share >= 0.003);
        var candidates = new List<(Rgb Color, bool Real)>();
        foreach (var s in coloured)
            if (s.Share >= 0.03 && s.Color.Value >= 0.30 && Vivid(s.Color) >= 0.22) candidates.Add((s.Color, true));
        foreach (var c in Partners(first)) candidates.Add((c, false));
        var best = Rgb.Hsv(Math.Max(0, first.Hue) + 150, 0.80, 0.62);
        var bestScore = 0.0;
        foreach (var (c, real) in candidates)
        {
            var s = Score(first, c, real);
            if (s > bestScore) { best = c; bestScore = s; }
        }
        return best;
    }

    public static double Vivid(Rgb c) => Math.Pow(c.Saturation, 1.2) * (0.35 + 0.65 * c.Value);

    private static double Harmony(Rgb a, Rgb b)
    {
        var gap = a.Hue < 0 || b.Hue < 0 ? 0 : Math.Abs(a.Hue - b.Hue);
        gap = Math.Min(gap, 360 - gap);
        if (gap < 12) return 0.55;
        if (gap <= 60) return 1.0;
        if (gap < 75) return 0.65;
        if (gap <= 120) return 0.20;
        return gap <= 165 ? 0.50 : 0.40;
    }

    private static List<Rgb> Partners(Rgb f)
    {
        var hue = Math.Max(0, f.Hue);
        double[] offsets = [-40, -28, 28, 40, -150, 150, 180], values = [0.42, 0.62, 0.86];
        var output = new List<Rgb>();
        foreach (var o in offsets) foreach (var v in values) output.Add(Rgb.Hsv(hue + o, 0.80, v));
        output.Add(Rgb.Hsv(hue, Math.Min(1, f.Saturation * 1.05), 0.36));
        return output;
    }

    private static double Score(Rgb f, Rgb p, bool real)
    {
        var d = Distance(f, p);
        if (d < 0.16) return -1;
        var muddy = p.Hue >= 50 && p.Hue <= 95 && p.Value < 0.6;
        var b = 0.50 * Harmony(f, p) + 0.28 * Vivid(p) + 0.22 * Math.Min(1, d / 0.35);
        return b + (real ? 0.12 : 0) - (muddy ? 0.4 : 0);
    }

    private static double Linear(double v) => v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);

    private static (double, double, double) Oklab(Rgb c)
    {
        double r = Linear(c.R), g = Linear(c.G), b = Linear(c.B);
        var l = Math.Cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
        var m = Math.Cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
        var s = Math.Cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s);
    }

    public static double Distance(Rgb a, Rgb b)
    {
        var p = Oklab(a);
        var q = Oklab(b);
        double x = p.Item1 - q.Item1, y = p.Item2 - q.Item2, z = p.Item3 - q.Item3;
        return Math.Sqrt(x * x + y * y + z * z);
    }
}

/// <summary>One song's sea: 颜色一 until the chorus, 颜色二 after it, and when the second colour has landed (ms).
/// A port of <c>apple/GluSpot/Sea/SeaPlan.swift</c>.</summary>
public sealed record SeaPlan(Rgb? First, Rgb? Second, int? ChangeEndMs)
{
    public static SeaPlan Plain { get; } = new(null, null, null);

    /// <summary>Both colours mixed for the theme (the same rule as 纯色); the plain surface without a cover.</summary>
    public (Rgb Before, Rgb After) Pair(bool dark, double mix)
    {
        if (First is not { } first)
        {
            var f = dark ? Rgb.DarkBase : Rgb.LightBase;
            return (f, f);
        }
        return (Tint.SolidSurface(first, dark, mix), Tint.SolidSurface(Second ?? first, dark, mix));
    }

    /// <summary>The field's edge: its own colour in the middle, shading a little toward the edges.</summary>
    public static Rgb Edge(Rgb centre, bool dark) => centre.Mixed(Rgb.Black, dark ? 0.24 : 0.10);

    /// <summary>How much of the page the new colour covers, 0…1 (1300 ms cover + 900 ms lead).</summary>
    public double Covered(int pos)
    {
        if (ChangeEndMs is not { } end) return 0;
        return Curve(Math.Clamp((pos - (end - 2200)) / 2200.0, 0, 1));
    }

    /// <summary>cubic-bezier(0.6, 0, 0.3, 1), slow-quick-slow.</summary>
    public static double Curve(double x)
    {
        if (x <= 0 || x >= 1) return x;
        static double At(double t, double a, double b)
        {
            var u = 1 - t;
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t;
        }
        double lo = 0, hi = 1;
        for (var i = 0; i < 24; i++)
        {
            var mid = (lo + hi) / 2;
            if (At(mid, 0.6, 0.3) < x) lo = mid; else hi = mid;
        }
        return At(lo, 0, 1);
    }

    /// <summary>The light under the bottom edge while the colour is being pushed up, 0…1.</summary>
    public double PushGlow(int pos)
    {
        if (ChangeEndMs is not { } end || pos < end - 2300 || pos > end + 600) return 0;
        var glow = 0.0;
        foreach (var (at, weight) in Pushes)
        {
            var since = ((pos - (end - 2200)) - Math.Floor(at)) / 1000;
            if (since < 0) continue;
            glow = Math.Max(glow, (0.35 + 2.2 * weight) * Math.Min(1, since / 0.18) * Math.Exp(-since / 0.26));
        }
        return Math.Clamp(glow, 0, 1);
    }

    /// <summary>Push times (ms from the change's beginning) and weights, closer together as it goes.</summary>
    private static readonly (double At, double Weight)[] Pushes = MakePushes();

    private static (double, double)[] MakePushes()
    {
        const double span = 2200;
        var first = Math.Min(800, span * 0.25);
        var times = new List<double>();
        for (var t = 0.0; t < span; t += first * Math.Pow(120 / first, t / span)) times.Add(t);
        var edges = times.Select(t => t / span).Append(1).ToList();
        var weights = edges.Zip(edges.Skip(1), (a, b) => Math.Max(0, Curve(b) - Curve(a))).ToList();
        var total = Math.Max(1e-9, weights.Sum());
        return times.Zip(weights, (t, w) => (t, w / total)).ToArray();
    }
}
