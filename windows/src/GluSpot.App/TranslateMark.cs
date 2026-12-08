using System.Text.RegularExpressions;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Path = Microsoft.UI.Xaml.Shapes.Path;
using global::Windows.Foundation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>The translate mark of 6.52 (local/translation_icon.py; the Mac's TranslateMark): two arcs, 中 and A,
/// from the supplied 1024 viewBox path. Each toggle turns the whole mark half a turn clockwise on a spring; the arcs
/// turn with it, the letters ride the circle and stay upright, so on and off are told apart by where 中 and A sit.
/// On: full ink on a soft capsule; off: dimmed.</summary>
public sealed partial class TranslateMark : Grid
{
    private const string Source = "M213.333333 640v85.333333a85.333333 85.333333 0 0 0 78.933334 85.12L298.666667 810.666667h128v85.333333H298.666667a170.666667 170.666667 0 0 1-170.666667-170.666667v-85.333333h85.333333z m554.666667-213.333333l187.733333 469.333333h-91.946666l-51.242667-128h-174.506667l-51.157333 128h-91.904L682.666667 426.666667h85.333333z m-42.666667 123.093333L672.128 682.666667h106.325333L725.333333 549.76zM341.333333 85.333333v85.333334h170.666667v298.666666H341.333333v128H256v-128H85.333333V170.666667h170.666667V85.333333h85.333333z m384 42.666667a170.666667 170.666667 0 0 1 170.666667 170.666667v85.333333h-85.333333V298.666667a85.333333 85.333333 0 0 0-85.333334-85.333334h-128V128h128zM256 256H170.666667v128h85.333333V256z m170.666667 0H341.333333v128h85.333334V256z";
    // In the source: lower-left arc, A, A's hole, 中, upper-right arc, the two holes in 中.
    private static readonly List<List<Point>> Parts = SvgPolygons(Source);

    private readonly Path _arcs = Shape(0, 4);
    private readonly Path _zh = Shape(3, 5, 6);
    private readonly Path _a = Shape(1, 2);
    private readonly RotateTransform _turn = new() { CenterX = 512, CenterY = 512 };
    private readonly TranslateTransform _zhAt = new(), _aAt = new();
    private readonly Point _zhMid = Mid(3, 5, 6), _aMid = Mid(1, 2);
    private readonly Border _plate = new() { Width = 34, Height = 28, CornerRadius = new CornerRadius(14), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private double _at, _to, _v;
    private bool _running, _on;
    private DateTime _last;

    public TranslateMark()
    {
        Width = 40;
        Height = 34;
        Glass.Round(_plate, 14);
        _plate.BackgroundTransition = new BrushTransition { Duration = TimeSpan.FromMilliseconds(200) };
        Children.Add(_plate);
        var canvas = new Canvas { Width = 1024, Height = 1024 };
        _arcs.RenderTransform = _turn;
        _zh.RenderTransform = _zhAt;
        _a.RenderTransform = _aAt;
        canvas.Children.Add(_arcs);
        canvas.Children.Add(_zh);
        canvas.Children.Add(_a);
        Children.Add(new Viewbox { Width = 17, Height = 17, Child = canvas, IsHitTestVisible = false });
        ActualThemeChanged += (_, _) => Ink();
        Unloaded += (_, _) => Run(false);
        Pose();
    }

    /// <summary>Shows on or off; animated, it turns on clockwise from where it is.</summary>
    public void Set(bool on, bool animate)
    {
        var flip = on != _on;
        _on = on;
        Ink();
        if (!animate)
        {
            _at = _to = on ? 1 : 0;
            _v = 0;
            Pose();
            return;
        }
        if (!flip) return;
        _to += 1;
        _last = DateTime.Now;
        Run(true);
    }

    private void Ink()
    {
        var ink = ActualTheme == ElementTheme.Light ? Colors.Black : Colors.White;
        var fill = new SolidColorBrush(Color.FromArgb((byte)(_on ? 255 : 107), ink.R, ink.G, ink.B));
        _arcs.Fill = _zh.Fill = _a.Fill = fill;
        _plate.Background = new SolidColorBrush(Color.FromArgb((byte)(_on ? 36 : 0), ink.R, ink.G, ink.B));
    }

    private void Run(bool on)
    {
        if (on == _running) return;
        _running = on;
        if (on) CompositionTarget.Rendering += Step;
        else CompositionTarget.Rendering -= Step;
    }

    // .spring(duration: 0.5, bounce: 0): critically damped, response 0.5 s.
    private void Step(object? sender, object e)
    {
        var now = DateTime.Now;
        var dt = Math.Min(0.05, (now - _last).TotalSeconds);
        _last = now;
        var w = 2 * Math.PI / 0.5;
        for (var i = 0; i < 4; i++)
        {
            var a = -w * w * (_at - _to) - 2 * w * _v;
            _v += a * dt / 4;
            _at += _v * dt / 4;
        }
        if (Math.Abs(_at - _to) < 0.0005 && Math.Abs(_v) < 0.005)
        {
            // Two half turns look the same as none: keep the numbers small.
            _at = _to = _to % 2;
            _v = 0;
            Run(false);
        }
        Pose();
    }

    private void Pose()
    {
        var deg = _at * 180;
        _turn.Angle = deg;
        Slide(_zhAt, _zhMid, deg);
        Slide(_aAt, _aMid, deg);
    }

    /// <summary>A letter's middle carried round the circle, the letter itself upright.</summary>
    private static void Slide(TranslateTransform t, Point mid, double deg)
    {
        var a = deg * Math.PI / 180;
        double x = mid.X - 512, y = mid.Y - 512;
        t.X = 512 + x * Math.Cos(a) - y * Math.Sin(a) - mid.X;
        t.Y = 512 + x * Math.Sin(a) + y * Math.Cos(a) - mid.Y;
    }

    private static Path Shape(params int[] parts)
    {
        var g = new PathGeometry { FillRule = FillRule.EvenOdd };
        foreach (var i in parts)
        {
            var pts = Parts[i];
            var seg = new PolyLineSegment();
            foreach (var p in pts.Skip(1)) seg.Points.Add(p);
            var f = new PathFigure { StartPoint = pts[0], IsClosed = true, IsFilled = true };
            f.Segments.Add(seg);
            g.Figures.Add(f);
        }
        return new Path { Data = g };
    }

    private static Point Mid(params int[] parts)
    {
        var all = parts.SelectMany(i => Parts[i]).ToList();
        return new Point((all.Min(p => p.X) + all.Max(p => p.X)) / 2, (all.Min(p => p.Y) + all.Max(p => p.Y)) / 2);
    }

    /// <summary>The few SVG path commands the mark uses (M L H V A Z, absolute and relative), one polygon per move;
    /// arcs are sampled (SvgPath on the Mac).</summary>
    private static List<List<Point>> SvgPolygons(string d)
    {
        var tokens = Regex.Matches(d, @"[MmLlHhVvAaZz]|[-+]?(?:\d*\.\d+|\d+)(?:[eE][-+]?\d+)?").Select(m => m.Value).ToList();
        var i = 0;
        var cmd = "";
        double x = 0, y = 0, sx = 0, sy = 0;
        var output = new List<List<Point>>();
        double Num() => double.Parse(tokens[i++], System.Globalization.CultureInfo.InvariantCulture);
        while (i < tokens.Count)
        {
            if (char.IsLetter(tokens[i][0])) cmd = tokens[i++];
            var rel = cmd == cmd.ToLowerInvariant();
            switch (cmd.ToLowerInvariant())
            {
                case "m":
                {
                    double nx = Num(), ny = Num();
                    if (rel && output.Count > 0) { nx += x; ny += y; }
                    x = sx = nx;
                    y = sy = ny;
                    output.Add([new Point(x, y)]);
                    cmd = rel ? "l" : "L";
                    break;
                }
                case "z":
                    x = sx;
                    y = sy;
                    break;
                case "l":
                {
                    double nx = Num(), ny = Num();
                    if (rel) { nx += x; ny += y; }
                    x = nx;
                    y = ny;
                    output[^1].Add(new Point(x, y));
                    break;
                }
                case "h":
                {
                    var n = Num();
                    x = rel ? x + n : n;
                    output[^1].Add(new Point(x, y));
                    break;
                }
                case "v":
                {
                    var n = Num();
                    y = rel ? y + n : n;
                    output[^1].Add(new Point(x, y));
                    break;
                }
                case "a":
                {
                    double r1 = Num(), r2 = Num(), phi = Num();
                    bool large = Num() != 0, sweep = Num() != 0;
                    double nx = Num(), ny = Num();
                    if (rel) { nx += x; ny += y; }
                    output[^1].AddRange(Arc(x, y, r1, r2, phi, large, sweep, nx, ny));
                    x = nx;
                    y = ny;
                    break;
                }
                default:
                    i++;
                    break;
            }
        }
        return output;
    }

    /// <summary>Endpoint arc to points (SVG implementation notes, F.6.5).</summary>
    private static IEnumerable<Point> Arc(double x1, double y1, double rxIn, double ryIn, double phiDeg, bool large, bool sweep, double x2, double y2, int steps = 32)
    {
        if (Math.Abs(x1 - x2) < 1e-6 && Math.Abs(y1 - y2) < 1e-6) yield break;
        double rx = Math.Abs(rxIn), ry = Math.Abs(ryIn);
        if (rx < 1e-6 || ry < 1e-6) { yield return new Point(x2, y2); yield break; }
        double phi = phiDeg * Math.PI / 180, cp = Math.Cos(phi), sp = Math.Sin(phi);
        double dx = (x1 - x2) / 2, dy = (y1 - y2) / 2, x1p = cp * dx + sp * dy, y1p = -sp * dx + cp * dy;
        var lam = x1p * x1p / (rx * rx) + y1p * y1p / (ry * ry);
        if (lam > 1) { rx *= Math.Sqrt(lam); ry *= Math.Sqrt(lam); }
        double sign = large == sweep ? -1 : 1;
        var numer = Math.Max(0, rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p);
        var denom = rx * rx * y1p * y1p + ry * ry * x1p * x1p;
        var coef = denom == 0 ? 0 : sign * Math.Sqrt(numer / denom);
        double cxp = coef * rx * y1p / ry, cyp = -coef * ry * x1p / rx;
        double cx = cp * cxp - sp * cyp + (x1 + x2) / 2, cy = sp * cxp + cp * cyp + (y1 + y2) / 2;
        static double Angle(double ux, double uy, double vx, double vy)
        {
            var n = Math.Sqrt(ux * ux + uy * uy) * Math.Sqrt(vx * vx + vy * vy);
            var a = n == 0 ? 0 : Math.Acos(Math.Clamp((ux * vx + uy * vy) / n, -1, 1));
            return ux * vy - uy * vx < 0 ? -a : a;
        }
        var t1 = Angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry);
        var dt = Angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry);
        if (!sweep && dt > 0) dt -= 2 * Math.PI;
        else if (sweep && dt < 0) dt += 2 * Math.PI;
        for (var k = 1; k <= steps; k++)
        {
            var t = t1 + dt * k / steps;
            yield return new Point(cx + rx * cp * Math.Cos(t) - ry * sp * Math.Sin(t), cy + rx * sp * Math.Cos(t) + ry * cp * Math.Sin(t));
        }
    }
}
