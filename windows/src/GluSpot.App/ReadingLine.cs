using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Text;
using Microsoft.Graphics.Canvas.UI.Xaml;
using GluSpot.Core.Lyrics;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using global::Windows.Foundation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>The line being read (the Mac's MacReadingLayer): every word is its own text whose ink fills left to
/// right with a soft front, rising in a wave through the sentence; a long note floats letter by letter with
/// the shared glyph wave. Timings, lift and growth come from the shared <see cref="Reading"/>.</summary>
public sealed partial class ReadingLine : Panel
{
    private sealed class Piece
    {
        public required int Unit { get; init; }
        public required int Glyph { get; init; }
        public required int Glyphs { get; init; }
        public required int Chars { get; init; }
        public required TextBlock Text { get; init; }
        public required GradientStop Front { get; init; }
        public required GradientStop Back { get; init; }
        /// <summary>A long note's letters (and asides) glow as they are sung: a blurred copy behind, in the ink.</summary>
        public Image? Glow { get; init; }
        public double Room { get; set; }
        // What was last written, so an unchanged word costs nothing (a written brush is drawn again).
        public float Lift = float.NaN, Grow = float.NaN, Shine = float.NaN;
        public double FrontAt = double.NaN, BackAt = double.NaN;
        public bool Started, Done, Painted;
    }

    private readonly List<Piece> _pieces = [];
    private IReadOnlyList<ReadUnit> _units = [];
    private double _size = 30;
    private bool _bloom;
    private Color _ink;

    public ReadingLine() => IsHitTestVisible = false;

    public void Set(IReadOnlyList<ReadUnit> units, double size, Color ink, bool bloom)
    {
        _units = units;
        _size = size;
        _ink = ink;
        _bloom = bloom;
        Children.Clear();
        _pieces.Clear();
        for (var i = 0; i < units.Count; i++)
        {
            var u = units[i];
            var spoken = Reading.IsCjk(u.Text) ? u.Text.Length : 1;
            // A long note floats letter by letter; asides glow whole.
            var apart = !bloom && (double)u.DurationMs / Math.Max(1, spoken) >= Reading.SparseMsPerUnit && u.Text.Length > 1;
            var texts = apart ? u.Text.Select(c => c.ToString()).ToList() : [u.Text];
            for (var k = 0; k < texts.Count; k++)
            {
                var front = new GradientStop { Offset = 0 };
                var back = new GradientStop { Offset = 0 };
                var t = new TextBlock
                {
                    Text = texts[k], FontSize = size, FontWeight = bloom ? FontWeights.SemiBold : FontWeights.Bold,
                    Foreground = new LinearGradientBrush { StartPoint = new Point(0, 0.5), EndPoint = new Point(1, 0.5), GradientStops = { front, back } },
                };
                Image? glow = null;
                if (apart || bloom)
                {
                    glow = new Image { Stretch = Stretch.None, Opacity = 0, IsHitTestVisible = false };
                    Children.Add(glow);
                }
                Children.Add(t);
                _pieces.Add(new Piece { Unit = i, Glyph = k, Glyphs = texts.Count, Chars = apart ? 1 : Math.Max(1, texts[k].Length), Text = t, Front = front, Back = back, Glow = glow });
            }
        }
        InvalidateMeasure();
    }

    protected override Size MeasureOverride(Size available)
    {
        foreach (var p in _pieces)
        {
            p.Text.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            p.Glow?.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        }
        return Lay(available.Width, arrange: false);
    }

    protected override Size ArrangeOverride(Size final)
    {
        Lay(final.Width, arrange: true);
        return final;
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
                    _pieces[k].Text.Arrange(new Rect(x, y, d.Width, d.Height));
                    _pieces[k].Text.CenterPoint = new Vector3((float)d.Width / 2, (float)d.Height / 2, 0);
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
            var family = p.Text.FontFamily?.Source is { Length: > 0 } f && f != "XamlAutoFontFamily" ? f : "Segoe UI";
            using var format = new CanvasTextFormat { FontSize = (float)_size, FontWeight = p.Text.FontWeight, FontFamily = family, WordWrapping = CanvasWordWrapping.NoWrap };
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
                lift = 0.12 * f.Lift;
                grow = f.Scale;
                read = f.Read;
                glow = f.Glow;
            }
            else
            {
                var level = _bloom && read > 0 ? 0.5 + 0.5 * Reading.Smooth(read) : 0;
                lift = 0.08 * Reading.Lift(sentence, p.Unit, n);
                grow = 1 + Reading.SparseGrowth * level;
                glow = Reading.SparseGlow * level;
                if (_bloom) read = read > 0 ? 1 : 0;
            }
            // Sub-pixel steps of the rise are kept (whole-pixel steps showed as a stutter); unchanged values are skipped.
            var y = (float)(-lift * _size);
            var gr = (float)grow;
            if (Math.Abs(y - p.Lift) > 0.01f || Math.Abs(gr - p.Grow) > 0.0002f || float.IsNaN(p.Lift))
            {
                p.Lift = y;
                p.Grow = gr;
                var move = new Vector3(0, y, 0);
                var size = new Vector3(gr, gr, 1);
                p.Text.Translation = move;
                p.Text.Scale = size;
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
                p.Front.Offset = fa;
                p.Back.Offset = ba;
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
