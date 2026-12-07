using GluSpot.Core.Lyrics;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Composition;
using global::Windows.Foundation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>The sung line with the player page's reading (MacIslandLyric): one line however long, centred when it
/// fits, otherwise scrolling along with the line's time; both ends fade over 10 px.</summary>
public sealed partial class IslandLyric : Grid
{
    private readonly Canvas _host = new();
    // The line is drawn off to the side and shown through an alpha mask, so its ends fade to nothing whatever is
    // under the island (glass shows the desktop through it), not into a guessed colour.
    private readonly Canvas _stage = new() { IsHitTestVisible = false };
    private readonly Border _view = new() { IsHitTestVisible = false };
    private readonly ReadingLine _reading = new();
    private readonly TextBlock _plain = new() { FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.NoWrap };
    private CompositionVisualSurface? _surface;
    private SpriteVisual? _sprite;
    private CompositionColorGradientStop[] _stops = [];
    private double _fades = -1;
    private LyricLine? _line;
    private double _size = 15;
    private Color _ink = Colors.White;
    public bool Centered { get; set; } = true;

    public IslandLyric()
    {
        IsHitTestVisible = false;
        _host.Children.Add(_reading);
        _host.Children.Add(_plain);
        _stage.Children.Add(_host);
        // Far outside the clip: never seen itself, only through the surface below.
        _stage.RenderTransform = new TranslateTransform { X = -30000 };
        Children.Add(_stage);
        Children.Add(_view);
        SizeChanged += (_, _) =>
        {
            Clip = new RectangleGeometry { Rect = new Rect(0, 0, ActualWidth, ActualHeight) };
            _host.Width = ActualWidth;
            _host.Height = ActualHeight;
            Mask();
        };
        Loaded += (_, _) => Mask();
    }

    /// <summary>The surface of the line, masked by a gradient that is clear over the outer 10 px while it scrolls.</summary>
    private void Mask()
    {
        if (ActualWidth <= 0 || ActualHeight <= 0) return;
        var c = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(this).Compositor;
        if (_surface is null)
        {
            _surface = c.CreateVisualSurface();
            _surface.SourceVisual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(_host);
            var source = c.CreateSurfaceBrush(_surface);
            source.Stretch = CompositionStretch.None;
            source.HorizontalAlignmentRatio = 0;
            source.VerticalAlignmentRatio = 0;
            var mask = c.CreateLinearGradientBrush();
            mask.StartPoint = new System.Numerics.Vector2(0, 0.5f);
            mask.EndPoint = new System.Numerics.Vector2(1, 0.5f);
            _stops = new CompositionColorGradientStop[4];
            for (var i = 0; i < 4; i++)
            {
                _stops[i] = c.CreateColorGradientStop(i / 3f, Colors.White);
                mask.ColorStops.Add(_stops[i]);
            }
            var brush = c.CreateMaskBrush();
            brush.Source = source;
            brush.Mask = mask;
            _sprite = c.CreateSpriteVisual();
            _sprite.Brush = brush;
            Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.SetElementChildVisual(_view, _sprite);
        }
        var size = new System.Numerics.Vector2((float)ActualWidth, (float)ActualHeight);
        _surface.SourceSize = size;
        _sprite!.Size = size;
        _fades = -1;
    }

    private void Ends(double fades)
    {
        if (_stops.Length != 4 || fades == _fades || ActualWidth <= 0) return;
        _fades = fades;
        var edge = (float)Math.Min(0.45, 10 / ActualWidth);
        var end = Color.FromArgb((byte)(255 * (1 - fades)), 255, 255, 255);
        _stops[0].Offset = 0;
        _stops[0].Color = end;
        _stops[1].Offset = edge;
        _stops[1].Color = Colors.White;
        _stops[2].Offset = 1 - edge;
        _stops[2].Color = Colors.White;
        _stops[3].Offset = 1;
        _stops[3].Color = end;
    }

    /// <summary>The line (null shows <paramref name="fallback"/> plainly), its size and ink; <paramref name="edge"/> is
    /// the colour under the ends to fade into (null: no fade, as on a bare bar).</summary>
    public void Set(LyricLine? line, string fallback, double size, Color ink, Color? edge)
    {
        var changed = !ReferenceEquals(line, _line) || size != _size || ink != _ink;
        _line = line;
        _size = size;
        _ink = ink;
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
        Ends(natural > w ? 1 : 0);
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
    private double _target = 1, _scale = 1, _kick = -1, _push, _pushAt;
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
        RenderTransform = new CompositeTransform();
        PointerEntered += (_, _) => { _target = 1.10; Hovered?.Invoke(this, true); };
        PointerExited += (_, _) => { _target = 1; Hovered?.Invoke(this, false); };
        Click += (_, _) => { _kick = 0; _kickAt = DateTime.UtcNow; };
        SetKind(kind);
    }

    public void SetKind(IslandGlyphs.Kind kind)
    {
        _kind = kind;
        _glyph.Data = IslandGlyphs.Build(kind, Side - 2 * 5.25);
    }

    public IslandGlyphs.Kind Kind => _kind;

    /// <summary>The pointer came onto (true) or left (false) this key.</summary>
    public event Action<IslandKey, bool>? Hovered;

    /// <summary>How far the key gives way sideways while a neighbour is hovered (old neighbor_displacement).</summary>
    public double Push { set => _push = value; }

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
        _pushAt += (_push - _pushAt) * 0.3;
        var st = (CompositeTransform)RenderTransform;
        st.ScaleX = s;
        st.ScaleY = s;
        st.TranslateX = _pushAt;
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

/// <summary>The island's lights (MacIslandRipples): a soft ring of pearl light with a violet edge. A control's press
/// sends a short one (0.38 s) out from the control; previous, next and the song change send a long one (1.72 s) from
/// the cover that reaches the card's far edge.</summary>
public sealed partial class IslandRipples : Grid
{
    private sealed record Ripple(DateTime Start, Point Centre, bool Album, double Source, SpriteVisual Shape, CompositionColorGradientStop[] Stops);

    private readonly List<Ripple> _list = [];
    private DateTime _lastAlbum = DateTime.MinValue;
    private ContainerVisual? _layer;

    public IslandRipples() => IsHitTestVisible = false;

    /// <summary>A light island (dark ink): softer, cooler light.</summary>
    public bool Light { get; set; }

    public void Press(Point centre, double side) => Add(centre, false, side * 0.42);

    /// <summary>From the cover; a press of previous or next and the song change it brings make one light, not two.</summary>
    public void Album(Point centre)
    {
        if ((DateTime.UtcNow - _lastAlbum).TotalSeconds <= 1.2) return;
        _lastAlbum = DateTime.UtcNow;
        Add(centre, true, 0);
    }

    private void Add(Point centre, bool album, double source)
    {
        // Drawn on the compositor: its gradient stops change every frame and show at once.
        var c = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(this).Compositor;
        if (_layer is null)
        {
            _layer = c.CreateContainerVisual();
            Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.SetElementChildVisual(this, _layer);
        }
        var brush = c.CreateRadialGradientBrush();
        var stops = new CompositionColorGradientStop[8];
        for (var i = 0; i < 8; i++)
        {
            stops[i] = c.CreateColorGradientStop(i / 7f, Colors.Transparent);
            brush.ColorStops.Add(stops[i]);
        }
        var sprite = c.CreateSpriteVisual();
        sprite.Brush = brush;
        _layer.Children.InsertAtTop(sprite);
        _list.Add(new Ripple(DateTime.UtcNow, centre, album, source, sprite, stops));
        while (_list.Count > 4) Retire(_list[0]);
    }

    private void Retire(Ripple r)
    {
        _list.Remove(r);
        _layer?.Children.Remove(r.Shape);
        r.Shape.Dispose();
    }

    /// <summary>One frame, over a card of <paramref name="w"/> × <paramref name="h"/>.</summary>
    public void Tick(double w, double h)
    {
        var now = DateTime.UtcNow;
        foreach (var r in _list.ToList())
        {
            var elapsed = (now - r.Start).TotalSeconds;
            var duration = r.Album ? 1.72 : 0.38;
            if (elapsed >= duration) { Retire(r); continue; }
            Draw(r, elapsed, duration, w, h);
        }
    }

    private void Draw(Ripple rp, double elapsed, double duration, double w, double h)
    {
        var p = elapsed / duration;
        var c = rp.Centre;
        var shortSide = Math.Min(w, h);
        double lum, maxR, startR, expansion;
        if (rp.Album)
        {
            var travel = Math.Min(1, elapsed / 1.5);
            expansion = 0.4 * travel + 0.6 * travel * travel;
            var tail = Math.Max(0, 1 - Math.Max(0, elapsed - 1.5) / 0.22);
            lum = Math.Min(1, expansion / 0.09) * (1 - 0.22 * expansion) * tail;
            maxR = Math.Max(0, w - c.X);
            startR = 0;
        }
        else
        {
            lum = Math.Min(1, p / 0.10) * Math.Pow(1 - p, 1.05);
            var room = Math.Min(Math.Max(0, c.Y), Math.Max(0, h - c.Y));
            maxR = Math.Min(shortSide * 0.60, Math.Max(shortSide * 0.46, room * 1.18));
            startR = Math.Min(maxR * 0.83, Math.Max(3, rp.Source));
            expansion = 1 - Math.Pow(1 - p, 1.7);
        }
        var radius = startR + (maxR - startR) * expansion;
        var band = Math.Max(8.25, shortSide * (rp.Album ? 0.30 : 0.15));
        var g = radius + band * 1.8;
        rp.Shape.Size = new System.Numerics.Vector2((float)(g * 2), (float)(g * 2));
        rp.Shape.Offset = new System.Numerics.Vector3((float)(c.X - g), (float)(c.Y - g), 0);
        var light = Light;
        (double R, double G, double B) pearl = light ? (225, 219, 242) : (255, 252, 248);
        (double R, double G, double B) chroma = light ? (145, 130, 190) : (187, 171, 238);
        Color Col((double R, double G, double B) k, double a) =>
            Color.FromArgb((byte)Math.Clamp(a * Math.Max(0, lum), 0, 255), (byte)k.R, (byte)k.G, (byte)k.B);
        var inner = Math.Max(0, radius - band * 1.6) / g;
        var at = inner;
        double Next(double x) => at = Math.Max(at + 0.001, Math.Min(1, x));
        var stops = new (Color, double)[]
        {
            (Col(pearl, 0), 0),
            (Col(pearl, 0), inner),
            (Col(chroma, light ? 24 : 39), Next((radius - band * 0.95) / g)),
            (Col(pearl, light ? 58 : 103), Next((radius - band * 0.24) / g)),
            (Col(pearl, light ? 78 : 145), Next(radius / g)),
            (Col(pearl, light ? 45 : 83), Next((radius + band * 0.38) / g)),
            (Col(chroma, light ? 10 : 17), Next((radius + band * 1.15) / g)),
            (Col(pearl, 0), 1),
        };
        for (var i = 0; i < 8; i++)
        {
            rp.Stops[i].Color = stops[i].Item1;
            rp.Stops[i].Offset = (float)Math.Min(1, stops[i].Item2);
        }
    }
}
