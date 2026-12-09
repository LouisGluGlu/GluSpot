using GluSpot.Core.Lyrics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Text;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using global::Windows.Foundation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>A bracketed vocal once read (MacAsideDissolve): it breaks into grains from left to right, each grain lifting
/// and fading, while behind them a blur condenses column by column and stays as the line's rest. <see cref="Phase"/>
/// runs 0…1 over <see cref="Reading.DissolveMs"/>. The text is drawn once; each frame only places grains and strips.</summary>
internal sealed partial class AsideDissolve : Grid
{
    private const double Sweep = 0.45, Flight = 0.55;
    private const float Pad = 24, BlurPad = 8;
    private const int Strips = 48;

    private readonly string _text;
    private readonly float _size;
    private readonly global::Windows.UI.Text.FontWeight _weight;
    private readonly Color _ink;
    private readonly CanvasControl _canvas = new() { Margin = new Thickness(-Pad), IsHitTestVisible = false };
    private double _phase;
    private CanvasRenderTarget? _crisp, _blur;
    private Grain[] _grains = [];
    private float _side, _w, _h;
    private readonly TextBlock _shape;
    private double _laidAt = -1;

    private readonly record struct Grain(float X, float Y, float Cover, float Fx, float A, float B);

    public AsideDissolve(string text, double size, Color ink, global::Windows.UI.Text.FontWeight weight)
    {
        _text = text;
        _size = (float)size;
        _ink = ink;
        _weight = weight;
        IsHitTestVisible = false;
        HorizontalAlignment = HorizontalAlignment.Left;
        // Laid out as the plain aside is, wrapping where it wraps, so the row keeps its height (unwrapped, a long aside
        // lost its second line while it broke up and the rows below jumped up, then down again); never seen.
        _shape = new TextBlock { Text = text, FontSize = size, FontWeight = weight, Opacity = 0, TextWrapping = TextWrapping.WrapWholeWords };
        Children.Add(_shape);
        SizeChanged += (_, _) =>
        {
            if (Math.Abs(_shape.ActualWidth - _laidAt) < 0.5) return;
            _crisp?.Dispose();
            _blur?.Dispose();
            _crisp = _blur = null;
            _canvas.Invalidate();
        };
        _canvas.Draw += OnDraw;
        Children.Add(_canvas);
        Unloaded += (_, _) =>
        {
            _canvas.RemoveFromVisualTree();
            _crisp?.Dispose();
            _blur?.Dispose();
            _crisp = _blur = null;
        };
    }

    /// <summary>How faded the row now is (its look): the blur settles at the ink the plain aside then rests in, so
    /// handing over to it at the end shows no change of colour.</summary>
    public double Rest
    {
        get => _rest;
        set
        {
            var r = Math.Clamp(value, 0, 1);
            if (Math.Abs(r - _rest) < 0.004) return;
            _rest = r;
            _canvas.Invalidate();
        }
    }
    private double _rest = 1;

    /// <summary>Raised once, after the first frame that shows the text (the canvas draws a frame after it is put up).</summary>
    public event Action? Drawn;
    private bool _drawn;

    public double Phase
    {
        get => _phase;
        set
        {
            var p = Math.Clamp(value, 0, 1);
            if (Math.Abs(p - _phase) < 0.002) return;
            _phase = p;
            _canvas.Invalidate();
        }
    }

    private void Prepare(CanvasControl sender)
    {
        var device = sender.Device;
        var width = _shape.ActualWidth;
        if (width <= 0) return;
        _laidAt = width;
        using var format = new CanvasTextFormat { FontSize = _size, FontWeight = _weight, WordWrapping = CanvasWordWrapping.WholeWord };
        Fonts.Apply(format);
        // Win2D measures a little wider than XAML: the slack keeps its lines breaking where the laid-out text's do (BlurText).
        using var layout = new CanvasTextLayout(device, _text, format, (float)(width + Math.Ceiling(width * 0.06) + 6), 10_000);
        _w = (float)Math.Ceiling(layout.LayoutBounds.Width);
        _h = (float)Math.Ceiling(layout.LayoutBounds.Height);
        if (_w < 1 || _h < 1) return;
        var dpi = sender.Dpi;
        _crisp = new CanvasRenderTarget(device, _w, _h, dpi);
        using (var ds = _crisp.CreateDrawingSession())
        {
            ds.Clear(Colors.Transparent);
            ds.DrawTextLayout(layout, 0, 0, _ink);
        }
        _blur = new CanvasRenderTarget(device, _w + 2 * BlurPad, _h + 2 * BlurPad, dpi);
        using (var ds = _blur.CreateDrawingSession())
        {
            ds.Clear(Colors.Transparent);
            using var blur = new GaussianBlurEffect { Source = _crisp, BlurAmount = 3, BorderMode = EffectBorderMode.Soft };
            ds.DrawImage(blur, BlurPad, BlurPad);
        }
        Sample(dpi / 96);
    }

    /// <summary>Grains carry the glyphs' ink: the crisp text sampled into cells of about a sixteenth of the size.</summary>
    private void Sample(float scale)
    {
        var bytes = _crisp!.GetPixelBytes();
        var pw = (int)_crisp.SizeInPixels.Width;
        var ph = (int)_crisp.SizeInPixels.Height;
        var random = new Random(_text.GetHashCode());
        var step = Math.Max(1, (int)(_size / 16));
        while (true)
        {
            var cell = Math.Max(1, (int)Math.Round(step * scale));
            var list = new List<Grain>();
            for (var y = 0; y + cell <= ph; y += cell)
                for (var x = 0; x + cell <= pw; x += cell)
                {
                    var sum = 0;
                    for (var dy = 0; dy < cell; dy++)
                        for (var dx = 0; dx < cell; dx++) sum += bytes[((y + dy) * pw + x + dx) * 4 + 3];
                    var cover = sum / (255.0 * cell * cell);
                    if (cover > 0.08)
                        list.Add(new Grain(x / scale, y / scale, (float)cover, (float)((x + cell / 2.0) / pw), (float)random.NextDouble(), (float)random.NextDouble()));
                }
            if (list.Count <= 1500)
            {
                _grains = [.. list];
                _side = step;
                return;
            }
            step++;
        }
    }

    private void OnDraw(CanvasControl sender, CanvasDrawEventArgs args)
    {
        if (_crisp is null) Prepare(sender);
        if (_crisp is null || _blur is null) return;
        if (!_drawn)
        {
            _drawn = true;
            DispatcherQueue.TryEnqueue(() => Drawn?.Invoke());
        }
        var ds = args.DrawingSession;
        var phase = _phase;

        // The blur condenses column by column behind the grains (strips across, each at its own point of the sweep).
        var full = _w + 2 * BlurPad;
        for (var i = 0; i < Strips; i++)
        {
            var x0 = full * i / Strips;
            var x1 = full * (i + 1) / Strips;
            var fx = Math.Clamp(((x0 + x1) / 2 - BlurPad) / _w, 0, 1);
            var local = Math.Clamp((phase - fx * Sweep) / Flight, 0, 1);
            var o = Reading.Smooth((local - 0.25) / 0.6) * Reading.Unread * _rest;
            if (o <= 0.004) continue;
            ds.DrawImage(_blur, new Rect(Pad - BlurPad + x0, Pad - BlurPad, x1 - x0, _h + 2 * BlurPad), new Rect(x0, 0, x1 - x0, _h + 2 * BlurPad), (float)o);
        }

        // The part not yet broken stays crisp.
        var front = (float)Math.Min(1, phase / Sweep);
        if (front < 1)
        {
            var from = _w * front;
            ds.DrawImage(_crisp, new Rect(Pad + from, Pad, _w - from, _h), new Rect(from, 0, _w - from, _h));
        }

        // The grains: each lifts on a half sine and fades out as it lands.
        var scale = Math.Max(0.6f, _size / 24);
        foreach (var g in _grains)
        {
            if (g.Fx * Sweep >= phase) continue;
            var local = Math.Clamp((phase - g.Fx * Sweep) / Flight, 0, 1);
            var up = (float)Math.Sin(Math.PI * local);
            var a = (1 - Reading.Smooth((local - 0.35) / 0.65)) * g.Cover;
            if (a <= 0.03) continue;
            var s = _side * (1 - 0.25f * up);
            var x = g.X + Pad + ((g.A - 0.5f) * 6 + 2) * scale * up;
            var y = g.Y + Pad - (2 + 6 * g.B) * scale * up;
            ds.FillRectangle(x, y, s, s, Color.FromArgb((byte)(a * _ink.A), _ink.R, _ink.G, _ink.B));
        }
    }
}
