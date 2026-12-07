using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using global::Windows.Foundation;
using global::Windows.UI;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace GluSpot.App;

/// <summary>GluSpot's loading mark (CatLoader in the Apple app, Android CatLoader): the cat's two eyeballs and its
/// striped tail going round clockwise; the tail stretches out as its tip races ahead, then draws in.</summary>
public sealed partial class CatLoader : Canvas
{
    private static readonly Color Orange = Color.FromArgb(255, 0xEE, 0x87, 0x30);
    private static readonly Color Stripe = Color.FromArgb(255, 0xD0, 0x6A, 0x1C);
    private static readonly Color Cream = Color.FromArgb(255, 0xFF, 0xEC, 0xC7);
    private static readonly Color Pupil = Color.FromArgb(255, 0x57, 0x2E, 0x01);
    private readonly Path _tail = new() { Stroke = new SolidColorBrush(Orange), StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round };
    private readonly Path[] _stripes = [new() { Stroke = new SolidColorBrush(Stripe) }, new() { Stroke = new SolidColorBrush(Stripe) }];
    private readonly Ellipse[] _eyes = [new() { Fill = new SolidColorBrush(Cream) }, new() { Fill = new SolidColorBrush(Cream) }];
    private readonly Ellipse[] _pupils = [new() { Fill = new SolidColorBrush(Pupil) }, new() { Fill = new SolidColorBrush(Pupil) }];
    private readonly DateTime _start = DateTime.Now;
    private bool _on;

    public CatLoader()
    {
        Children.Add(_tail);
        foreach (var s in _stripes) Children.Add(s);
        for (var i = 0; i < 2; i++) { Children.Add(_eyes[i]); Children.Add(_pupils[i]); }
        Loaded += (_, _) => Run(true);
        Unloaded += (_, _) => Run(false);
    }

    private void Run(bool on)
    {
        if (on == _on) return;
        _on = on;
        if (on) CompositionTarget.Rendering += Frame;
        else CompositionTarget.Rendering -= Frame;
    }

    private static Geometry Arc(Point c, double r, double from, double by)
    {
        double a = from * Math.PI / 180, b = (from + by) * Math.PI / 180;
        var f = new PathFigure { StartPoint = new Point(c.X + r * Math.Cos(a), c.Y + r * Math.Sin(a)), IsClosed = false, IsFilled = false };
        f.Segments.Add(new ArcSegment
        {
            Point = new Point(c.X + r * Math.Cos(b), c.Y + r * Math.Sin(b)),
            Size = new Size(r, r),
            SweepDirection = SweepDirection.Clockwise,
            IsLargeArc = by > 180,
        });
        var g = new PathGeometry();
        g.Figures.Add(f);
        return g;
    }

    private void Frame(object? sender, object e)
    {
        var d = Math.Min(ActualWidth, ActualHeight);
        if (d <= 0) return;
        var t = (DateTime.Now - _start).TotalSeconds;
        var c = new Point(ActualWidth / 2, ActualHeight / 2);
        var ring = d * 0.34;
        // One turn every 1.8 s; one stretch-and-gather every 1.3 s, each leaving the tail further round.
        var turn = t % 1.8 / 1.8 * 360;
        var cycles = t / 1.3;
        var n = Math.Floor(cycles);
        var f = cycles - n;
        static double Ease(double x) => x * x * (3 - 2 * x);
        const double grow = 176;
        var (off, sweep) = f < 0.5
            ? (n * grow, 34 + grow * Ease(f * 2))
            : (n * grow + grow * Ease((f - 0.5) * 2), 34 + grow - grow * Ease((f - 0.5) * 2));
        var start = (turn + off) % 360;
        var tail = d * 0.15;
        _tail.StrokeThickness = tail;
        _tail.Data = Arc(c, ring, start, sweep);
        var ks = new[] { 0.38, 0.68 };
        for (var i = 0; i < 2; i++)
        {
            _stripes[i].StrokeThickness = tail;
            _stripes[i].Data = Arc(c, ring, start + sweep * ks[i], 8);
        }
        var tip = start + sweep;
        var gaps = new[] { 28.0, 60.0 };
        for (var i = 0; i < 2; i++)
        {
            var a = (tip + gaps[i]) * Math.PI / 180;
            double px = c.X + ring * Math.Cos(a), py = c.Y + ring * Math.Sin(a), r = d * 0.12;
            _eyes[i].Width = _eyes[i].Height = r * 2;
            SetLeft(_eyes[i], px - r);
            SetTop(_eyes[i], py - r);
            var ahead = (tip + gaps[i] + 90) * Math.PI / 180;
            double qx = px + r * 0.32 * Math.Cos(ahead), qy = py + r * 0.32 * Math.Sin(ahead), pr = r * 0.52;
            _pupils[i].Width = _pupils[i].Height = pr * 2;
            SetLeft(_pupils[i], qx - pr);
            SetTop(_pupils[i], qy - pr);
        }
    }
}

/// <summary>GluSpot's orange cat, idling (CatIdle): the artist's drawing in layers; the body breathes, the tail swings
/// about its root and the eyes blink (open, drowsy, shut, half-open).</summary>
public sealed partial class CatIdle : Grid
{
    private readonly record struct Pose(double Top, double Shut, double Dip);
    private const double Step = 0.22;
    private static readonly Pose[] Keys =
    [
        new(0, 0, 0), new(0, 0, 0), new(0, 0, 2), new(0, 1, 7), new(0, 1, 7), new(18, 0, 7), new(8, 0, 7), new(0, 0, 7), new(0, 0, 3),
    ];
    private static readonly Color White = Color.FromArgb(255, 0xFF, 0xEC, 0xC7);
    private static readonly Color Dark = Color.FromArgb(255, 0x57, 0x2E, 0x01);
    private readonly Canvas _canvas = new() { Width = 412, Height = 412 };
    private readonly Image _body = new() { Width = 412, Height = 412, Source = Picture("CatBody.png") };
    private readonly Image _tail = new() { Width = 412, Height = 412, Source = Picture("CatTail.png") };
    private readonly RotateTransform _bend = new() { CenterX = 318, CenterY = 362 };
    private readonly ScaleTransform _breath = new() { CenterX = 206, CenterY = 378 };
    private readonly (Ellipse White, Ellipse Pupil, Path Shut)[] _eyes = new (Ellipse, Ellipse, Path)[2];
    private readonly DateTime _start = DateTime.Now;
    private bool _on;

    private static BitmapImage? Picture(string name)
    {
        var file = System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", name);
        return File.Exists(file) ? new BitmapImage(new Uri(file)) : null;
    }

    public CatIdle()
    {
        _tail.RenderTransform = _bend;
        _body.RenderTransform = _breath;
        _canvas.Children.Add(_tail);
        _canvas.Children.Add(_body);
        var at = new[] { (130.0, 150.0, 134.0), (215.5, 149.0, 208.5) };
        for (var i = 0; i < 2; i++)
        {
            var (cx, cy, px) = at[i];
            var w = new Ellipse { Width = 71, Height = 71, Fill = new SolidColorBrush(White) };
            Canvas.SetLeft(w, cx - 35.5);
            Canvas.SetTop(w, cy - 35.5);
            var p = new Ellipse { Width = 35, Height = 35, Fill = new SolidColorBrush(Dark) };
            Canvas.SetLeft(p, px - 17.5);
            Canvas.SetTop(p, cy + 0.5 - 17.5);
            var curve = new PathFigure { StartPoint = new Point(cx - 31, cy + 8) };
            curve.Segments.Add(new QuadraticBezierSegment { Point1 = new Point(cx, cy + 46), Point2 = new Point(cx + 31, cy + 8) });
            var g = new PathGeometry();
            g.Figures.Add(curve);
            var s = new Path { Data = g, Stroke = new SolidColorBrush(Dark), StrokeThickness = 6, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, Opacity = 0 };
            _canvas.Children.Add(w);
            _canvas.Children.Add(p);
            _canvas.Children.Add(s);
            _eyes[i] = (w, p, s);
        }
        Children.Add(new Viewbox { Child = _canvas, Stretch = Stretch.Uniform });
        IsHitTestVisible = false;
        Loaded += (_, _) => Run(true);
        Unloaded += (_, _) => Run(false);
    }

    private void Run(bool on)
    {
        if (on == _on) return;
        _on = on;
        if (on) CompositionTarget.Rendering += Frame;
        else CompositionTarget.Rendering -= Frame;
    }

    private static Pose At(double s)
    {
        var x = s / Step;
        var i = Math.Clamp((int)x, 0, Keys.Length - 1);
        Pose a = Keys[i], b = Keys[(i + 1) % Keys.Length];
        var f = Math.Clamp(x - i, 0, 1);
        var e = f * f * (3 - 2 * f);
        double Mix(double p, double q) => p + (q - p) * e;
        return new Pose(Mix(a.Top, b.Top), Mix(a.Shut, b.Shut), Mix(a.Dip, b.Dip));
    }

    private void Frame(object? sender, object e)
    {
        var loop = Keys.Length * Step;
        var s = (DateTime.Now - _start).TotalSeconds % loop;
        var p = At(s);
        _breath.ScaleY = (344 - p.Dip) / 344;
        _bend.Angle = 6 * Math.Sin(s / loop * 2 * Math.PI);
        foreach (var (white, pupil, shut) in _eyes)
        {
            // Squinting brings the top edge down; shut, the eye is a soft curve.
            var open = 1 - p.Shut;
            var h = Math.Max(1, (71 - p.Top) * open);
            white.Height = h;
            white.Opacity = pupil.Opacity = open;
            shut.Opacity = p.Shut;
            var cy = Canvas.GetTop(pupil) + 17.5;
            Canvas.SetTop(white, cy + 35.5 - h);
        }
    }
}
