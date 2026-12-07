namespace GluSpot.Core.Colors;

/// <summary>An sRGB colour with channels in 0…1; a port of <c>Rgb</c> in <c>apple/GluSpot/Sea/SeaColors.swift</c>.</summary>
public readonly record struct Rgb(double R, double G, double B)
{
    public static readonly Rgb White = new(1, 1, 1);
    public static readonly Rgb Black = new(0, 0, 0);
    /// <summary>Ambient.lightBase / darkBase: the page without a cover colour.</summary>
    public static readonly Rgb LightBase = new(247 / 255.0, 247 / 255.0, 245 / 255.0);
    public static readonly Rgb DarkBase = new(16 / 255.0, 17 / 255.0, 20 / 255.0);

    public double Value => Math.Max(R, Math.Max(G, B));
    private double Min => Math.Min(R, Math.Min(G, B));
    public double Saturation => Value <= 0 ? 0 : (Value - Min) / Value;
    public double Lightness => (Value + Min) / 2;

    /// <summary>Degrees, or -1 for a grey.</summary>
    public double Hue
    {
        get
        {
            var d = Value - Min;
            if (d <= 1e-6) return -1;
            double h;
            if (Value == R) h = (G - B) / d % 6;
            else if (Value == G) h = (B - R) / d + 2;
            else h = (R - G) / d + 4;
            h *= 60;
            return h < 0 ? h + 360 : h;
        }
    }

    public static Rgb Hsv(double hue, double s, double v)
    {
        var m360 = hue % 360;
        double hh = (m360 < 0 ? m360 + 360 : m360) / 60, c = v * s, m = v - c;
        var x = c * (1 - Math.Abs(hh % 2 - 1));
        return (int)hh switch
        {
            0 => new(c + m, x + m, m),
            1 => new(x + m, c + m, m),
            2 => new(m, c + m, x + m),
            3 => new(m, x + m, c + m),
            4 => new(x + m, m, c + m),
            _ => new(c + m, m, x + m),
        };
    }

    public Rgb Mixed(Rgb o, double t) => new(R + (o.R - R) * t, G + (o.G - G) * t, B + (o.B - B) * t);

    public static Rgb FromHex(int hex) => new((hex >> 16 & 255) / 255.0, (hex >> 8 & 255) / 255.0, (hex & 255) / 255.0);

    public (byte R, byte G, byte B) Bytes =>
        ((byte)Math.Round(Math.Clamp(R, 0, 1) * 255), (byte)Math.Round(Math.Clamp(G, 0, 1) * 255), (byte)Math.Round(Math.Clamp(B, 0, 1) * 255));

    private static double Linear(double v) => v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
    public static double Luminance(Rgb c) => 0.2126 * Linear(c.R) + 0.7152 * Linear(c.G) + 0.0722 * Linear(c.B);

    public static double Contrast(Rgb a, Rgb b)
    {
        double x = Luminance(a), y = Luminance(b);
        return (Math.Max(x, y) + 0.05) / (Math.Min(x, y) + 0.05);
    }
}

public readonly record struct Swatch(Rgb Color, double Share);
