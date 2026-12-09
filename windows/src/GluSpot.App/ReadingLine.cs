using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Text;
using Microsoft.Graphics.Canvas.UI.Xaml;
using GluSpot.Core.Lyrics;
using Microsoft.UI.Composition;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using global::Windows.Foundation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>The line being read (the Mac's MacReadingLayer): every word is its own text whose ink fills left to
/// right with a soft front, rising in a wave through the sentence; a long note floats letter by letter with
/// the shared glyph wave. Timings, lift and growth come from the shared <see cref="Reading"/>.
/// As on the Mac, a word is drawn once and each frame only moves layers: the word's text (laid out by XAML, so it
/// matches the other lines) is a mask, kept out of sight, over a compositor gradient that is the fill. A frame
/// changes only compositor properties (place, scale, the gradient's stops); changing the text's own brush made
/// XAML draw every word again each frame, and frames were dropped.</summary>
public sealed partial class ReadingLine : Panel
{
    private sealed class Piece
    {
        public required int Unit { get; init; }
        public required int Glyph { get; init; }
        public required int Glyphs { get; init; }
        public required int Chars { get; init; }
        public required TextBlock Text { get; init; }
        public required CompositionColorGradientStop Front { get; init; }
        public required CompositionColorGradientStop Back { get; init; }
        public required SpriteVisual Sprite { get; init; }
        public required CompositionSurfaceBrush Shape { get; init; }
        /// <summary>The size the word's mask was drawn at (DIPs), and at what scale.</summary>
        public Vector2 Drawn;
        public double DrawnScale;
        public Vector3 At;
        /// <summary>The word's middle in the line, so an aside's words can spread as the whole line grows.</summary>
        public Vector2 Mid;
        /// <summary>A long note's letters (and asides) glow as they are sung: a blurred copy behind, in the ink.</summary>
        public Image? Glow { get; init; }
        public double Room { get; set; }
        // What was last written, so an unchanged word costs nothing (a written brush is drawn again).
        public float Lift = float.NaN, Grow = float.NaN, Shine = float.NaN;
        public double FrontAt = double.NaN, BackAt = double.NaN;
        public bool Started, Done, Painted;
    }

    /// <summary>How far a read word rises, and a long note's letters, as a share of the text size. The Mac's 0.08 and
    /// 0.12 are 3 to 5 px here: a word crept up a pixel at a time and the rise read as small and stepping.</summary>
    public const double RiseLine = 0.14, RiseGlyph = 0.2;

    /// <summary>An aside rises only as far as it then rests (LyricsView.Lifted, the Mac's 0.08), and its words grow as
    /// one line from its left edge, as it rests, so its first word stays put and handing over moves nothing.</summary>
    public const double RiseAside = 0.08;

    private Vector2 _centre;

    private readonly List<Piece> _pieces = [];
    private IReadOnlyList<ReadUnit> _units = [];
    private double _size = 30;
    private bool _bloom;
    private Color _ink;

    /// <summary>The words' texts: laid out by XAML (so a word takes the room the plain line gives it) and never seen.</summary>
    private readonly Canvas _texts = new() { Opacity = 0, IsHitTestVisible = false };
    /// <summary>Room around a word's mask for strokes that reach past its box.</summary>
    private float Pad => (float)Math.Ceiling(_size * 0.12);
    private static Microsoft.UI.Composition.CompositionGraphicsDevice? _graphics;
    private readonly Compositor _c;
    private readonly ContainerVisual _layer;

    public ReadingLine()
    {
        IsHitTestVisible = false;
        _c = ElementCompositionPreview.GetElementVisual(this).Compositor;
        _layer = _c.CreateContainerVisual();
        ElementCompositionPreview.SetElementChildVisual(this, _layer);
    }

    public void Set(IReadOnlyList<ReadUnit> units, double size, Color ink, bool bloom)
    {
        _units = units;
        _size = size;
        _ink = ink;
        _bloom = bloom;
        Children.Clear();
        _texts.Children.Clear();
        _layer.Children.RemoveAll();
        _pieces.Clear();
        Children.Add(_texts);
        var white = new SolidColorBrush(Microsoft.UI.Colors.White);
        for (var i = 0; i < units.Count; i++)
        {
            var u = units[i];
            var spoken = Reading.IsCjk(u.Text) ? u.Text.Length : 1;
            // A long note floats letter by letter; an aside keeps each word whole (one glow), filled left to right.
            var apart = !bloom && (double)u.DurationMs / Math.Max(1, spoken) >= Reading.SparseMsPerUnit && u.Text.Length > 1;
            var texts = apart ? u.Text.Select(c => c.ToString()).ToList() : [u.Text];
            for (var k = 0; k < texts.Count; k++)
            {
                // Bold as the plain, dissolving and resting aside are: a lighter weight showed as the aside shrinking
                // the moment it began to be read.
                var t = new TextBlock
                {
                    Text = texts[k], FontSize = size, FontWeight = FontWeights.Bold, Foreground = white,
                };
                Image? glow = null;
                if (apart || bloom)
                {
                    glow = new Image { Stretch = Stretch.None, Opacity = 0, IsHitTestVisible = false };
                    Children.Add(glow);
                }
                _texts.Children.Add(t);
                // The fill: ink up to the front, the unread ink after it, seen through the word's shape.
                var front = _c.CreateColorGradientStop(0, Microsoft.UI.Colors.Transparent);
                var back = _c.CreateColorGradientStop(0, Microsoft.UI.Colors.Transparent);
                var fill = _c.CreateLinearGradientBrush();
                fill.StartPoint = new Vector2(0, 0.5f);
                fill.EndPoint = new Vector2(1, 0.5f);
                fill.ColorStops.Add(front);
                fill.ColorStops.Add(back);
                // The word's shape: drawn once into its own surface (a surface of the XAML text's visual was closed
                // under the compositor when a line left, and the app went down).
                var shape = _c.CreateSurfaceBrush();
                shape.Stretch = CompositionStretch.Fill;
                shape.HorizontalAlignmentRatio = 0;
                shape.VerticalAlignmentRatio = 0;
                var word = _c.CreateMaskBrush();
                word.Source = fill;
                word.Mask = shape;
                var sprite = _c.CreateSpriteVisual();
                sprite.Brush = word;
                _layer.Children.InsertAtTop(sprite);
                _pieces.Add(new Piece { Unit = i, Glyph = k, Glyphs = texts.Count, Chars = apart ? 1 : Math.Max(1, texts[k].Length), Text = t, Front = front, Back = back, Glow = glow, Sprite = sprite, Shape = shape });
            }
        }
        InvalidateMeasure();
    }

    protected override Size MeasureOverride(Size available)
    {
        _texts.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        foreach (var p in _pieces)
        {
            p.Text.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            p.Glow?.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        }
        return Lay(available.Width, arrange: false);
    }

    protected override Size ArrangeOverride(Size final)
    {
        _centre = new Vector2(0, (float)final.Height / 2);
        Lay(final.Width, arrange: true);
        _texts.Arrange(new Rect(0, 0, final.Width, final.Height));
        return final;
    }

    /// <summary>Where a word sits for its rise: an aside's words also spread from the line's left edge as they grow, as
    /// the whole line does when it rests.</summary>
    private Vector3 Move(Piece p, float lift, float grow)
    {
        if (!_bloom || float.IsNaN(grow)) return new Vector3(0, lift, 0);
        var spread = (p.Mid - _centre) * (grow - 1);
        return new Vector3(spread.X, lift + spread.Y, 0);
    }

    /// <summary>Words wrap whole; the letters of one word stay together.</summary>
    private Size Lay(double width, bool arrange)
    {
        if (double.IsInfinity(width)) width = 100_000;
        double x = 0, y = 0, high = 0, widest = 0;
        var i = 0;
        while (i < _pieces.Count)
        {
            var j = i;
            double w = 0;
            while (j < _pieces.Count && _pieces[j].Unit == _pieces[i].Unit) { w += _pieces[j].Text.DesiredSize.Width; j++; }
            if (x > 0 && x + w > width + 0.5) { widest = Math.Max(widest, x); x = 0; y += high; high = 0; }
            for (var k = i; k < j; k++)
            {
                var d = _pieces[k].Text.DesiredSize;
                if (arrange)
                {
                    var p = _pieces[k];
                    Canvas.SetLeft(p.Text, x);
                    Canvas.SetTop(p.Text, y);
                    var pad = Pad;
                    var size = new Vector2((float)Math.Ceiling(d.Width) + 2 * pad, (float)Math.Ceiling(d.Height) + 2 * pad);
                    Draw(p, size, pad);
                    p.Sprite.Size = size;
                    p.Sprite.CenterPoint = new Vector3(size.X / 2, size.Y / 2, 0);
                    p.At = new Vector3((float)x - pad, (float)y - pad, 0);
                    p.Mid = new Vector2((float)(x + d.Width / 2), (float)(y + d.Height / 2));
                    p.Sprite.Offset = p.At + (float.IsNaN(p.Lift) ? Vector3.Zero : Move(p, p.Lift, p.Grow));
                    if (_pieces[k].Glow is { } g)
                    {
                        var room = Math.Ceiling(_size * 0.2 * 3);
                        _pieces[k].Room = room;
                        g.Arrange(new Rect(x - room, y - room, d.Width + 2 * room, d.Height + 2 * room));
                        g.CenterPoint = new Vector3((float)(d.Width / 2 + room), (float)(d.Height / 2 + room), 0);
                    }
                }
                x += d.Width;
                high = Math.Max(high, d.Height);
            }
            if (_units[_pieces[i].Unit].SpaceAfter && j < _pieces.Count) x += _size * 0.26;
            i = j;
        }
        widest = Math.Max(widest, x);
        return new Size(Math.Min(width, widest), y + high);
    }

    /// <summary>The word's mask: its text in white, drawn once (again only for a new size or scale).</summary>
    private void Draw(Piece p, Vector2 size, float pad)
    {
        var scale = XamlRoot?.RasterizationScale ?? 1;
        if (p.Drawn == size && p.DrawnScale == scale) return;
        p.Drawn = size;
        p.DrawnScale = scale;
        try
        {
            var device = CanvasDevice.GetSharedDevice();
            _graphics ??= Microsoft.Graphics.Canvas.UI.Composition.CanvasComposition.CreateCompositionGraphicsDevice(_c, device);
            var px = new global::Windows.Foundation.Size(Math.Ceiling(size.X * scale), Math.Ceiling(size.Y * scale));
            var surface = _graphics.CreateDrawingSurface(px, Microsoft.Graphics.DirectX.DirectXPixelFormat.B8G8R8A8UIntNormalized,
                Microsoft.Graphics.DirectX.DirectXAlphaMode.Premultiplied);
            var family = p.Text.FontFamily?.Source is { Length: > 0 } f && f != "XamlAutoFontFamily" && !f.Contains('#') ? f : "Segoe UI";
            using var format = new CanvasTextFormat { FontSize = (float)_size, FontWeight = p.Text.FontWeight, WordWrapping = CanvasWordWrapping.NoWrap };
            Fonts.Apply(format, family);
            using var layout = new CanvasTextLayout(device, p.Text.Text, format, size.X, size.Y);
            using (var ds = Microsoft.Graphics.Canvas.UI.Composition.CanvasComposition.CreateDrawingSession(surface,
                       new Rect(0, 0, px.Width, px.Height), (float)(96 * scale)))
            {
                ds.Clear(Microsoft.UI.Colors.Transparent);
                ds.DrawTextLayout(layout, pad, pad, Microsoft.UI.Colors.White);
            }
            p.Shape.Surface = surface;
        }
        catch (Exception e) { CrashLog.Write("reading-word", e); }
    }

    /// <summary>The glow of one piece: its text in the ink, blurred (sigma = 0.2 of the size, as on the Mac), drawn once.</summary>
    private void Bake(Piece p)
    {
        if (p.Glow is not { } g || XamlRoot is null) return;
        var d = p.Text.DesiredSize;
        if (d.Width <= 0 || d.Height <= 0) return;
        try
        {
            var room = p.Room > 0 ? p.Room : Math.Ceiling(_size * 0.2 * 3);
            var device = CanvasDevice.GetSharedDevice();
            var scale = XamlRoot.RasterizationScale;
            var image = new CanvasImageSource(device, (float)(d.Width + 2 * room), (float)(d.Height + 2 * room), (float)(96 * scale));
            var family = p.Text.FontFamily?.Source is { Length: > 0 } f && f != "XamlAutoFontFamily" && !f.Contains('#') ? f : "Segoe UI";
            using var format = new CanvasTextFormat { FontSize = (float)_size, FontWeight = p.Text.FontWeight, WordWrapping = CanvasWordWrapping.NoWrap };
            Fonts.Apply(format, family);
            using var layout = new CanvasTextLayout(device, p.Text.Text, format, (float)d.Width + 4, (float)d.Height);
            using var text = new CanvasCommandList(device);
            using (var ds = text.CreateDrawingSession()) ds.DrawTextLayout(layout, (float)room, (float)room, _ink);
            using var blur = new GaussianBlurEffect { Source = text, BlurAmount = (float)(_size * 0.2), BorderMode = EffectBorderMode.Soft };
            using (var ds = image.CreateDrawingSession(Microsoft.UI.Colors.Transparent)) ds.DrawImage(blur);
            g.Source = image;
        }
        catch (Exception e)
        {
            // No glow is better than no line.
            CrashLog.Write("reading-glow", e);
            g.Visibility = Visibility.Collapsed;
        }
    }

    /// <summary>Moves every piece to <paramref name="pos"/> (ms).</summary>
    public void Tick(int pos)
    {
        if (_pieces.Count == 0) return;
        var n = _units.Count;
        double sum = 0;
        for (var k = 0; k < n; k++) sum += _units[k].Progress(pos);
        var sentence = sum / Math.Max(1, n);
        var dim = Color.FromArgb((byte)(Reading.Unread * 255), _ink.R, _ink.G, _ink.B);
        foreach (var p in _pieces)
        {
            var u = _units[p.Unit];
            double lift, grow, glow, read = u.Progress(pos);
            if (p.Glyphs > 1 || (p.Glow is not null && !_bloom))
            {
                var f = Reading.Glyph((double)(pos - u.StartMs) / Math.Max(1, u.DurationMs), p.Glyph, p.Glyphs);
                lift = RiseGlyph * f.Lift;
                grow = f.Scale;
                read = f.Read;
                glow = f.Glow;
            }
            else
            {
                var level = _bloom && read > 0 ? 0.5 + 0.5 * Reading.Smooth(read) : 0;
                lift = (_bloom ? RiseAside : RiseLine) * Reading.Lift(sentence, p.Unit, n);
                grow = 1 + Reading.SparseGrowth * level;
                glow = Reading.SparseGlow * level;
            }
            // Sub-pixel steps of the rise are kept (whole-pixel steps showed as a stutter); unchanged values are skipped.
            var y = (float)(-lift * _size);
            var gr = (float)grow;
            if (Math.Abs(y - p.Lift) > 0.01f || Math.Abs(gr - p.Grow) > 0.0002f || float.IsNaN(p.Lift))
            {
                p.Lift = y;
                p.Grow = gr;
                var move = Move(p, y, gr);
                var size = new Vector3(gr, gr, 1);
                p.Sprite.Offset = p.At + move;
                p.Sprite.Scale = size;
                if (p.Glow is { } g)
                {
                    g.Translation = move;
                    g.Scale = size;
                }
            }
            if (p.Glow is { } gl && (Math.Abs((float)glow - p.Shine) > 0.004f || float.IsNaN(p.Shine)))
            {
                if (glow > 0.01 && gl.Source is null) Bake(p);
                p.Shine = (float)glow;
                gl.Opacity = glow;
            }
            // A finished or untouched word has no front inside it, so no edge of ink shows before it is sung.
            var feather = 0.75 / p.Chars;
            var front = (1 + feather) * read;
            var fa = Math.Clamp(front - feather, 0, 1);
            var ba = Math.Clamp(front, 0, 1);
            if (Math.Abs(fa - p.FrontAt) > 0.002 || Math.Abs(ba - p.BackAt) > 0.002 || double.IsNaN(p.FrontAt))
            {
                p.FrontAt = fa;
                p.BackAt = ba;
                p.Front.Offset = (float)fa;
                p.Back.Offset = (float)ba;
            }
            var started = read > 0;
            var done = read >= 1;
            if (started != p.Started || done != p.Done || !p.Painted)
            {
                p.Painted = true;
                p.Started = started;
                p.Done = done;
                p.Front.Color = started ? _ink : dim;
                p.Back.Color = done ? _ink : dim;
            }
        }
    }
}
