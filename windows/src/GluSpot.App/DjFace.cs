using System.Numerics;
using GluSpot.Core.Colors;
using Microsoft.Graphics.Canvas.Brushes;
using Microsoft.Graphics.Canvas.Geometry;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>私人 DJ in the cover's place (DjFace.swift, from Android BroadcastIndicator.kt): a round face in the cover's
/// colour whose eyes sit on a sphere, looking about while it waits and speaking while the voice plays.</summary>
public sealed partial class DjFace : Grid
{
    public enum Mood { Preparing, Speaking, Idle }

    private readonly CanvasControl _canvas = new() { IsHitTestVisible = false };
    private readonly DateTime _start = DateTime.Now;
    private bool _rendering;

    public Mood Now { get; set; } = Mood.Idle;
    public Rgb Accent { get; set; } = new(1 / 3.0, 1 / 3.0, 1 / 3.0);
    public string Seed { get; set; } = "";

    public DjFace()
    {
        IsHitTestVisible = false;
        Children.Add(_canvas);
        _canvas.Draw += (s, e) => Paint(e.DrawingSession, (float)s.ActualWidth, (float)s.ActualHeight);
        Loaded += (_, _) => Run(Visibility == Visibility.Visible);
        Unloaded += (_, _) => { Run(false); _canvas.RemoveFromVisualTree(); };
        RegisterPropertyChangedCallback(VisibilityProperty, (_, _) => Run(Visibility == Visibility.Visible && IsLoaded));
    }

    private void Run(bool on)
    {
        if (on == _rendering) return;
        _rendering = on;
        if (on) CompositionTarget.Rendering += OnFrame;
        else CompositionTarget.Rendering -= OnFrame;
    }

    private void OnFrame(object? sender, object e) => _canvas.Invalidate();

    // The moments of the blinks, as the desktop's.
    private static readonly double[] Blinks = MakeBlinks();

    private static double[] MakeBlinks()
    {
        var output = new List<double>();
        var t = 1.4;
        while (t < 900) { output.Add(t); t += 1.9; output.Add(t); t += 0.24; }
        return [.. output];
    }

    private readonly record struct Look(double Yaw, double Pitch, double Roll, double Split, double W, double H, double Tilt, double Wander);

    private static Look LookOf(Mood m) => m switch
    {
        Mood.Idle => new(28.49, 28.62, -13, 15.46, 0.186, 0.412, 0, 1),
        Mood.Preparing => new(-16, 6, -6, 16.5, 0.20, 0.40, 0, 0.55),
        _ => new(8, 4, -8, 16, 0.22, 0.48, -6, 1.15),
    };

    private enum Ease { Both, Out, Into }

    private static (double, double, double, double) Curve(Ease e) => e switch
    {
        Ease.Out => (0.22, 1, 0.36, 1),
        Ease.Into => (0.55, 0, 0.85, 0.35),
        _ => (0.42, 0, 0.58, 1),
    };

    private readonly record struct Key(double T, double V, Ease E);
    private sealed record Motion4(double Duration, double Wander, Dictionary<string, Key[]> Tracks);

    private static Key[] K((double T, double V)[] p, Dictionary<int, Ease>? ease = null) =>
        p.Select((x, i) => new Key(x.T, x.V, ease is not null && ease.TryGetValue(i, out var e) ? e : Ease.Both)).ToArray();

    private static readonly Dictionary<string, Motion4> Clips = new()
    {
        ["working"] = new(2.4, 0.35, new()
        {
            ["pitch"] = K([(0, 9), (0.3, 13), (0.6, 9), (0.9, 13), (1.2, 9), (1.6, 6), (2, 10), (2.4, 9)]),
            ["yaw"] = K([(0, 6), (1.2, 10), (1.6, -4), (2, 4), (2.4, 6)]), ["eye_h"] = K([(0, 0.86)]),
        }),
        ["coding"] = new(3, 0.15, new()
        {
            ["yaw"] = K([(0, -16), (0.45, -16), (0.7, -4), (1.1, -4), (1.35, 9), (1.8, 9), (2.05, 18), (2.55, 18), (2.8, -16), (3, -16)],
                new() { [2] = Ease.Out, [4] = Ease.Out, [6] = Ease.Out, [8] = Ease.Into }),
            ["pitch"] = K([(0, 4), (2.55, 7), (2.8, 3), (3, 4)]), ["roll"] = K([(0, -2), (1.5, 2), (3, -2)]),
            ["eye_h"] = K([(0, 0.78)]), ["eye_w"] = K([(0, 1.08)]),
        }),
        ["thinking"] = new(2.8, 0.25, new()
        {
            ["yaw"] = K([(0, -16), (1.4, -22), (2.8, -16)]), ["pitch"] = K([(0, -16), (1.4, -20), (2.8, -16)]), ["roll"] = K([(0, 6), (1.4, 9), (2.8, 6)]),
        }),
        ["suspicious"] = new(3.2, 0, new()
        {
            ["yaw"] = K([(0, -20), (0.5, -20), (1.3, 20), (2.1, 20), (2.9, -20), (3.2, -20)]), ["roll"] = K([(0, -5), (1.3, 5), (2.9, -5), (3.2, -5)]),
            ["eye_h"] = K([(0, 0.46)]), ["eye_w"] = K([(0, 1.2)]), ["sway"] = K([(0, -0.02), (1.3, 0.02), (2.9, -0.02), (3.2, -0.02)]),
        }),
    };

    private static double Bezier(double x0, (double A, double B, double C, double D) c)
    {
        var x = Math.Clamp(x0, 0, 1);
        static double Sample(double a, double b, double s) => (((1 - 3 * b + 3 * a) * s + (3 * b - 6 * a)) * s * s) + 3 * a * s;
        var s = x;
        for (var i = 0; i < 8; i++)
        {
            var err = Sample(c.A, c.C, s) - x;
            var d = 3 * (1 - 3 * c.C + 3 * c.A) * s * s + 2 * (3 * c.C - 6 * c.A) * s + 3 * c.A;
            if (Math.Abs(err) < 1e-6 || Math.Abs(d) < 1e-6) break;
            s -= err / d;
        }
        return Sample(c.B, c.D, Math.Clamp(s, 0, 1));
    }

    private static double Value(Motion4 clip, string name, double t, double rest)
    {
        if (!clip.Tracks.TryGetValue(name, out var keys) || keys.Length == 0) return rest;
        if (t <= keys[0].T) return keys[0].V;
        for (var i = 0; i + 1 < keys.Length; i++)
        {
            var (a, b) = (keys[i], keys[i + 1]);
            if (t <= b.T) return a.V + (b.V - a.V) * Bezier((t - a.T) / Math.Max(1e-6, b.T - a.T), Curve(b.E));
        }
        return keys[^1].V;
    }

    private static double Noise(double t, double period, double seed)
    {
        var p = t / period * 2 * Math.PI;
        return 0.55 * Math.Sin(p + seed) + 0.30 * Math.Sin(2 * p + seed * 1.7 + 1.1) + 0.15 * Math.Sin(3 * p + seed * 2.3 + 2.4);
    }

    private static double Lid(double t)
    {
        foreach (var s in Blinks)
        {
            if (t < s) break;
            var k = (t - s) / 0.18;
            if (k <= 1) return k < 0.45 ? 1 - k / 0.45 : (k - 0.45) / 0.55;
        }
        return 1;
    }

    /// <summary>The cover's colour, held dark enough for white eyes.</summary>
    private static Rgb Body(Rgb accent)
    {
        var m = new Rgb(10 / 255.0, 10 / 255.0, 12 / 255.0).Mixed(accent, 0.72);
        static double Lin(double c) => c <= 0.04045 ? c / 12.92 : Math.Pow((c + 0.055) / 1.055, 2.4);
        static double Srgb(double c) => Math.Clamp(c <= 0.0031308 ? 12.92 * c : 1.055 * Math.Pow(c, 1 / 2.4) - 0.055, 0, 1);
        var l = 0.2126 * Lin(m.R) + 0.7152 * Lin(m.G) + 0.0722 * Lin(m.B);
        if (l <= 0.18) return m;
        var k = 0.17 / l;
        return new Rgb(Srgb(Lin(m.R) * k), Srgb(Lin(m.G) * k), Srgb(Lin(m.B) * k));
    }

    private static Color C(Rgb c, double a = 1) => Color.FromArgb((byte)(a * 255), (byte)(c.R * 255), (byte)(c.G * 255), (byte)(c.B * 255));

    private static ((double, double, double), (double, double, double)) Spin((double X, double Y, double Z) u, (double X, double Y, double Z) v, double deg)
    {
        var a = deg * Math.PI / 180;
        var (c, s) = (Math.Cos(a), Math.Sin(a));
        return ((u.X * c + v.X * s, u.Y * c + v.Y * s, u.Z * c + v.Z * s), (v.X * c - u.X * s, v.Y * c - u.Y * s, v.Z * c - u.Z * s));
    }

    private void Paint(Microsoft.Graphics.Canvas.CanvasDrawingSession g, float width, float height)
    {
        if (width < 4 || height < 4) return;
        var t = (DateTime.Now - _start).TotalSeconds;
        var mood = Now;
        var ex = LookOf(mood);
        var odd = Seed.Sum(ch => ch) % 2 == 1;
        var clip = Clips[mood == Mood.Speaking ? (odd ? "coding" : "working") : mood == Mood.Preparing ? (odd ? "suspicious" : "thinking") : "working"];
        var local = t % clip.Duration;
        var wander = ex.Wander * clip.Wander;
        var yaw = ex.Yaw + (Noise(t, 11.3, 0.4) * 5.5 + Noise(t, 3.7, 2.1) * 1.6) * wander + Value(clip, "yaw", local, 0);
        var pitch = ex.Pitch + (Noise(t, 9.1, 1.3) * 4.2 + Noise(t, 4.3, 0.7) * 1.3) * wander + Value(clip, "pitch", local, 0);
        var roll = ex.Roll + Noise(t, 13.7, 3.2) * 2.2 * wander + Value(clip, "roll", local, 0);
        var radius = Math.Min(width, height) * 0.46 * 0.88;
        var cx = width / 2 + Noise(t, 7.9, 1.9) * 0.006 * radius + Value(clip, "sway", local, 0) * radius;
        var cy = height / 2 + Noise(t, 5.3, 0.3) * 0.007 * radius;
        var b = Body(Accent);
        var white = new Rgb(1, 1, 1);
        using (var fill = new CanvasRadialGradientBrush(g,
                   [
                       new Microsoft.Graphics.Canvas.Brushes.CanvasGradientStop { Position = 0, Color = C(b.Mixed(white, 0.22)) },
                       new Microsoft.Graphics.Canvas.Brushes.CanvasGradientStop { Position = 0.42f, Color = C(b.Mixed(white, 0.06)) },
                       new Microsoft.Graphics.Canvas.Brushes.CanvasGradientStop { Position = 0.78f, Color = C(b) },
                       new Microsoft.Graphics.Canvas.Brushes.CanvasGradientStop { Position = 1, Color = C(b.Mixed(Rgb.Black, 0.30)) },
                   ])
               { Center = new Vector2((float)(cx - radius * 0.38), (float)(cy - radius * 0.46)), RadiusX = (float)(radius * 1.55), RadiusY = (float)(radius * 1.55) })
        {
            g.FillCircle((float)cx, (float)cy, (float)radius, fill);
        }
        (double, double, double) forward = (0, 0, 1), right = (1, 0, 0), down = (0, 1, 0);
        (forward, right) = Spin(forward, right, yaw);
        (down, forward) = Spin(down, forward, pitch);
        (right, down) = Spin(right, down, roll);
        var blink = 0.06 + 0.94 * Lid(t);
        var w = ex.W * Value(clip, "eye_w", local, 1) * radius;
        var h = ex.H * Value(clip, "eye_h", local, 1) * radius;
        var keep = g.Transform;
        foreach (var side in new[] { -1.0, 1.0 })
        {
            var (ef, er) = Spin(forward, right, ex.Split * side);
            if (ef.Item3 <= 0.02) continue;
            var a = side * ex.Tilt * Math.PI / 180;
            var (c, s) = (Math.Cos(a), Math.Sin(a));
            g.Transform = new Matrix3x2(
                (float)(er.Item1 * c + down.Item1 * s), (float)((er.Item2 * c + down.Item2 * s) * blink),
                (float)(-er.Item1 * s + down.Item1 * c), (float)((-er.Item2 * s + down.Item2 * c) * blink),
                (float)(cx + ef.Item1 * radius), (float)(cy + ef.Item2 * radius)) * keep;
            var r = (float)(Math.Min(w, h) / 2);
            g.FillRoundedRectangle((float)(-w / 2), (float)(-h / 2), (float)w, (float)h, r, r,
                Color.FromArgb((byte)(Math.Min(1, ef.Item3 / 0.12) * 255), 245, 246, 248));
        }
        g.Transform = keep;
    }
}
