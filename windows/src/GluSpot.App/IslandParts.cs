using GluSpot.Core.Lyrics;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using global::Windows.Foundation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>The sung line with the player page's reading (MacIslandLyric): one line however long, centred when it
/// fits, otherwise scrolling along with the line's time; both ends fade over 10 px.</summary>
public sealed partial class IslandLyric : Grid
{
    private readonly Canvas _host = new();
    private readonly ReadingLine _reading = new();
    private readonly TextBlock _plain = new() { FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.NoWrap };
    private readonly Border _fadeLeft = new() { Width = 10, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly Border _fadeRight = new() { Width = 10, HorizontalAlignment = HorizontalAlignment.Right };
    private LyricLine? _line;
    private double _size = 15;
    private Color _ink = Colors.White;
    private Color? _edge;
    public bool Centered { get; set; } = true;

    public IslandLyric()
    {
        IsHitTestVisible = false;
        _host.Children.Add(_reading);
        _host.Children.Add(_plain);
        Children.Add(_host);
        Children.Add(_fadeLeft);
        Children.Add(_fadeRight);
        SizeChanged += (_, _) => Clip = new RectangleGeometry { Rect = new Rect(0, 0, ActualWidth, ActualHeight) };
    }

    /// <summary>The line (null shows <paramref name="fallback"/> plainly), its size and ink; <paramref name="edge"/> is
    /// the colour under the ends to fade into (null: no fade, as on a bare bar).</summary>
    public void Set(LyricLine? line, string fallback, double size, Color ink, Color? edge)
    {
        var changed = !ReferenceEquals(line, _line) || size != _size || ink != _ink;
        _line = line;
        _size = size;
        _ink = ink;
        _edge = edge;
        Height = size * 1.45;
        if (changed)
        {
            if (line is not null)
            {
                _reading.Set(Reading.Units(line), size, ink, bloom: false);
                _reading.Visibility = Visibility.Visible;
                _plain.Visibility = Visibility.Collapsed;
            }
            else
            {
                _plain.Text = fallback;
                _plain.FontSize = size;
                _plain.Foreground = new SolidColorBrush(ink);
                _plain.Visibility = Visibility.Visible;
                _reading.Visibility = Visibility.Collapsed;
            }
        }
        else if (line is null && _plain.Text != fallback) _plain.Text = fallback;
        Fade(_fadeLeft, 0, edge);
        Fade(_fadeRight, 1, edge);
    }

    private static void Fade(Border b, double from, Color? edge)
    {
        if (edge is not { } c) { b.Background = null; return; }
        var g = new LinearGradientBrush { StartPoint = new Point(from, 0.5), EndPoint = new Point(1 - from, 0.5) };
        g.GradientStops.Add(new GradientStop { Color = c, Offset = 0 });
        g.GradientStops.Add(new GradientStop { Color = Color.FromArgb(0, c.R, c.G, c.B), Offset = 1 });
        b.Background = g;
    }

    public void Tick(int pos)
    {
        var shown = _line is null ? (UIElement)_plain : _reading;
        if (_line is not null) _reading.Tick(pos);
        shown.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var natural = shown.DesiredSize.Width;
        var w = ActualWidth;
        double x;
        // The ends fade only while the line is longer than the room and moves through it.
        var fades = natural > w ? 1 : 0;
        _fadeLeft.Opacity = fades;
        _fadeRight.Opacity = fades;
        if (natural <= w) x = Centered ? (w - natural) / 2 : 0;
        else
        {
            var t = _line is null ? 0 : Math.Clamp((double)(pos - _line.StartMs) / Math.Max(1, _line.EndMs - _line.StartMs), 0, 1);
            x = -(natural - w) * Math.Clamp(t * 1.15 - 0.08, 0, 1);
        }
        Canvas.SetLeft(shown, x);
        Canvas.SetTop(shown, Math.Max(0, (ActualHeight - shown.DesiredSize.Height) / 2));
    }
}

/// <summary>The island's control glyphs (MacIslandGlyph: 上一首, 暂停, 播放), redrawn from their 1024-unit paths.</summary>
public static class IslandGlyphs
{
    public enum Kind { Previous, Next, Play, Pause }

    public static Geometry Build(Kind kind, double size)
    {
        var k = size / 1024;
        var mirror = kind == Kind.Next;
        Point P(double x, double y) => new(mirror ? size - x * k : x * k, y * k);
        var g = new PathGeometry();
        PathFigure? f = null;
        void Move(double x, double y) { f = new PathFigure { StartPoint = P(x, y), IsClosed = true, IsFilled = true }; g.Figures.Add(f); }
        void Line(double x, double y) => f!.Segments.Add(new LineSegment { Point = P(x, y) });
        void Curve(double x, double y, double ax, double ay, double bx, double by) =>
            f!.Segments.Add(new BezierSegment { Point1 = P(ax, ay), Point2 = P(bx, by), Point3 = P(x, y) });
        void RoundRect(double x, double y, double w, double h, double r)
        {
            Move(x + r, y);
            Line(x + w - r, y);
            Curve(x + w, y + r, x + w - r * 0.45, y, x + w, y + r * 0.45);
            Line(x + w, y + h - r);
            Curve(x + w - r, y + h, x + w, y + h - r * 0.45, x + w - r * 0.45, y + h);
            Line(x + r, y + h);
            Curve(x, y + h - r, x + r * 0.45, y + h, x, y + h - r * 0.45);
            Line(x, y + r);
            Curve(x + r, y, x, y + r * 0.45, x + r * 0.45, y);
        }
        switch (kind)
        {
            case Kind.Play:
                Move(128, 138.667);
                Curve(202.176, 95.104, 128, 91.435, 161.323, 72);
                Line(865.323, 470.059);
                Curve(865.323, 553.942, 906.283, 493.227, 906.176, 530.859);
                Line(202.176, 928.896);
                Curve(128, 885.333, 161.216, 952.064, 128, 932.565);
                break;
            case Kind.Pause:
                RoundRect(194.4, 130.7, 158.9, 762.5, 44);
                RoundRect(670.7, 130.7, 158.9, 762.5, 44);
                break;
            default:
                Move(364.302, 465.603);
                Line(687.954, 218.588);
                Curve(781.745, 264.984, 726.37, 189.26, 781.745, 216.659);
                Line(781.745, 759.013);
                Curve(687.954, 805.411, 781.745, 807.338, 726.37, 834.739);
                Line(364.302, 558.397);
                Curve(364.302, 465.603, 333.701, 535.039, 333.701, 488.961);
                Move(238.945, 780.798);
                Line(238.945, 287.122);
                Curve(256.003, 211.281, 238.945, 267.494, 233.04, 226.646);
                Curve(315.751, 243.2, 281.527, 194.212, 315.751, 212.491);
                Line(315.751, 736.877);
                Curve(298.704, 812.718, 315.751, 756.505, 321.666, 797.351);
                Curve(238.945, 780.798, 273.17, 829.787, 238.945, 811.506);
                break;
        }
        return g;
    }
}

/// <summary>One transport key (MacIslandKey): a rounded glass square, 36 u (27 px) with a 13 u corner, a dark face
/// under light ink and a light one under dark ink (alpha 24, 36 for play / pause), the glyph at 232/255 ink.
/// Hover grows it 10 %; a press overshoots by 10.5 %.</summary>
public sealed partial class IslandKey : Button
{
    public const double Side = 36 * 0.75;
    private readonly Microsoft.UI.Xaml.Shapes.Path _glyph = new();
    private readonly Border _face = new();
    private readonly double _alpha;
    private IslandGlyphs.Kind _kind;
    private double _target = 1, _scale = 1, _kick = -1;
    private DateTime _kickAt;

    public IslandKey(IslandGlyphs.Kind kind, double alpha)
    {
        _alpha = alpha;
        Width = Side;
        Height = Side;
        Padding = new Thickness(0);
        MinWidth = 0;
        MinHeight = 0;
        BorderThickness = new Thickness(0);
        Background = new SolidColorBrush(Colors.Transparent);
        var corner = 13 * 0.75 * Side / 27;
        _face.CornerRadius = new CornerRadius(corner);
        _face.Width = Side;
        _face.Height = Side;
        _face.BorderThickness = new Thickness(1);
        var g = Side - 2 * 5.25;
        _glyph.Width = g;
        _glyph.Height = g;
        _glyph.HorizontalAlignment = HorizontalAlignment.Center;
        _glyph.VerticalAlignment = VerticalAlignment.Center;
        _face.Child = _glyph;
        Content = _face;
        Style = (Style)Application.Current.Resources["IslandKeyStyle"];
        RenderTransformOrigin = new Point(0.5, 0.5);
        RenderTransform = new ScaleTransform();
        PointerEntered += (_, _) => _target = 1.10;
        PointerExited += (_, _) => _target = 1;
        Click += (_, _) => { _kick = 0; _kickAt = DateTime.UtcNow; };
        SetKind(kind);
    }

    public void SetKind(IslandGlyphs.Kind kind)
    {
        _kind = kind;
        _glyph.Data = IslandGlyphs.Build(kind, Side - 2 * 5.25);
    }

    public IslandGlyphs.Kind Kind => _kind;

    public void SetInk(Color ink)
    {
        var light = (ink.R + ink.G + ink.B) / 3.0 >= 128;
        _face.Background = new SolidColorBrush(light ? Color.FromArgb((byte)_alpha, 18, 20, 24) : Color.FromArgb((byte)_alpha, 246, 247, 248));
        // The glass key's rim, lit from above.
        var rim = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0, 1) };
        rim.GradientStops.Add(new GradientStop { Color = Color.FromArgb(light ? (byte)70 : (byte)120, 255, 255, 255), Offset = 0 });
        rim.GradientStops.Add(new GradientStop { Color = Color.FromArgb(light ? (byte)14 : (byte)40, 255, 255, 255), Offset = 1 });
        _face.BorderBrush = rim;
        _glyph.Fill = new SolidColorBrush(Color.FromArgb(232, ink.R, ink.G, ink.B));
    }

    /// <summary>Hover and press springs, from the island's frame clock.</summary>
    public void Tick()
    {
        _scale += (_target - _scale) * 0.3;
        var s = _scale;
        if (_kick >= 0)
        {
            var t = (DateTime.UtcNow - _kickAt).TotalSeconds;
            if (t >= 0.34) _kick = -1;
            else s *= 1 + 0.105 * Math.Sin(Math.PI * t / 0.34);
        }
        var st = (ScaleTransform)RenderTransform;
        st.ScaleX = s;
        st.ScaleY = s;
    }
}

/// <summary>The island's cover (MacIslandFlipCover): hovered, it darkens and shows the window sign ("becomes the
/// window"); on a song change the old cover turns edge-on and the new one turns in (0.64 s), darkening toward
/// edge-on.</summary>
public sealed partial class IslandCover : Grid
{
    private readonly Border _image = new();
    private readonly ImageBrush _brush = new() { Stretch = Stretch.UniformToFill };
    private readonly Border _shade = new() { Background = new SolidColorBrush(Color.FromArgb(0, 0, 0, 0)), IsHitTestVisible = false };
    private readonly Border _hover = new() { Background = new SolidColorBrush(Color.FromArgb(107, 0, 0, 0)), Opacity = 0, IsHitTestVisible = false };
    private readonly FontIcon _sign = new() { Glyph = "", Foreground = new SolidColorBrush(Colors.White) };
    private readonly PlaneProjection _turn = new();
    private ImageSource? _next;
    private string _url = "";
    private DateTime _flipAt = DateTime.MinValue;
    private bool _swapped = true, _hovered;

    public IslandCover()
    {
        _hover.Child = _sign;
        _sign.HorizontalAlignment = HorizontalAlignment.Center;
        _sign.VerticalAlignment = VerticalAlignment.Center;
        Children.Add(_image);
        Children.Add(_shade);
        Children.Add(_hover);
        Projection = _turn;
        PointerEntered += (_, _) => _hovered = true;
        PointerExited += (_, _) => _hovered = false;
        Size(24, 4);
    }

    public void Size(double side, double radius)
    {
        Width = side;
        Height = side;
        var r = new CornerRadius(radius);
        _image.CornerRadius = r;
        _shade.CornerRadius = r;
        _hover.CornerRadius = r;
        _sign.FontSize = Math.Max(7, side * 0.4);
    }

    public void SetCover(string url)
    {
        if (url == _url && _image.Background is not null) return;
        var first = string.IsNullOrEmpty(_url) || _image.Background is null;
        _url = url;
        var img = string.IsNullOrEmpty(url) ? null : Format.Cover(url, 160);
        if (first)
        {
            Show(img);
            return;
        }
        _next = img;
        _swapped = false;
        _flipAt = DateTime.UtcNow;
    }

    private void Show(ImageSource? img)
    {
        _brush.ImageSource = img;
        // No cover yet: a quiet grey square where it will be.
        _image.Background = img is null ? new SolidColorBrush(Color.FromArgb(90, 128, 128, 128)) : _brush;
    }

    public void Tick()
    {
        _hover.Opacity += ((_hovered ? 1 : 0) - _hover.Opacity) * 0.3;
        var t = (DateTime.UtcNow - _flipAt).TotalSeconds;
        double angle;
        if (t >= 0.64) angle = 0;
        else if (t < 0.32) angle = 90 * (t / 0.32) * (t / 0.32);
        else
        {
            if (!_swapped) { Show(_next); _swapped = true; }
            var k = 1 - (t - 0.32) / 0.32;
            angle = -90 * k * k;
        }
        if (!_swapped && t >= 0.64) { Show(_next); _swapped = true; }
        _turn.RotationY = angle;
        ((SolidColorBrush)_shade.Background).Color = Color.FromArgb((byte)(255 * 0.4 * Math.Abs(Math.Sin(angle * Math.PI / 180))), 0, 0, 0);
    }
}
