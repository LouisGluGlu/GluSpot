using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Geometry;
using Microsoft.Graphics.Canvas.UI.Xaml;
using GluSpot.Core.Colors;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>The player page's 纯色 background and its 随副歌变色 form (the Apple app's SeaBackground): a vignette
/// field in 颜色一, and at the chorus 颜色二 growing from below the bottom edge as a soft ball, pushed up in
/// beats with a light under the edge. Drawn with composition brushes; it only redraws while the change is near.</summary>
public sealed partial class SeaBackground : Grid
{
    private readonly Compositor _c;
    private readonly ContainerVisual _root;
    private readonly CompositionRadialGradientBrush _field;
    private readonly CompositionRadialGradientBrush _after;
    private readonly CompositionRadialGradientBrush _ball;
    private readonly CompositionRadialGradientBrush _push;
    private readonly SpriteVisual _fieldVisual, _ballVisual, _pushVisual;
    private readonly CompositionColorGradientStop _pushInner, _pushMid, _pushOuter;
    private SeaPlan _plan = SeaPlan.Plain;
    private (Rgb Before, Rgb After) _pair = (Rgb.DarkBase, Rgb.DarkBase);
    private bool _sea;
    private bool _dark;
    private bool _rendering;
    // 灵动: the shapes are drawn with Win2D at a quarter of the size, blurred, and scaled up (BlobBackground).
    private List<Ambient.Blob> _blobs = [];
    private string _blobKey = "";
    private Image? _blobImage;
    private CanvasImageSource? _blobSource;
    private bool _dynamic;
    private bool _moving;
    private readonly DateTime _start = DateTime.Now;
    private TimeSpan _lastBlobFrame;
    private double _spread = 1;

    /// <summary>The song's position in ms.</summary>
    public Func<int> Position { get; set; } = () => 0;

    public SeaBackground()
    {
        _c = ElementCompositionPreview.GetElementVisual(this).Compositor;
        _root = _c.CreateContainerVisual();
        _field = Gradient();
        _after = Gradient();
        _ball = _c.CreateRadialGradientBrush();
        _ball.MappingMode = CompositionMappingMode.Absolute;
        var feather = 16;
        _ball.ColorStops.Add(_c.CreateColorGradientStop(0, Colors.Black));
        for (var k = 0; k <= feather; k++) _ball.ColorStops.Add(_c.CreateColorGradientStop(0, Colors.Black));
        _push = _c.CreateRadialGradientBrush();
        _push.MappingMode = CompositionMappingMode.Absolute;
        _pushInner = _c.CreateColorGradientStop(0, Colors.Transparent);
        _pushMid = _c.CreateColorGradientStop(0.40f, Colors.Transparent);
        _pushOuter = _c.CreateColorGradientStop(1, Colors.Transparent);
        _push.ColorStops.Add(_pushInner);
        _push.ColorStops.Add(_pushMid);
        _push.ColorStops.Add(_pushOuter);

        _fieldVisual = _c.CreateSpriteVisual();
        _fieldVisual.Brush = _field;
        _fieldVisual.RelativeSizeAdjustment = Vector2.One;
        var mask = _c.CreateMaskBrush();
        mask.Source = _after;
        mask.Mask = _ball;
        _ballVisual = _c.CreateSpriteVisual();
        _ballVisual.Brush = mask;
        _ballVisual.RelativeSizeAdjustment = Vector2.One;
        _ballVisual.IsVisible = false;
        _pushVisual = _c.CreateSpriteVisual();
        _pushVisual.Brush = _push;
        _pushVisual.RelativeSizeAdjustment = Vector2.One;
        _pushVisual.IsVisible = false;
        _root.Children.InsertAtTop(_fieldVisual);
        _root.Children.InsertAtTop(_ballVisual);
        _root.Children.InsertAtTop(_pushVisual);
        _root.RelativeSizeAdjustment = Vector2.One;
        ElementCompositionPreview.SetElementChildVisual(this, _root);

        SizeChanged += (_, _) => { Paint(); if (_dynamic) DrawBlobs(); else Draw(); };
        Unloaded += (_, _) => Render(false);
    }

    private CompositionRadialGradientBrush Gradient()
    {
        var b = _c.CreateRadialGradientBrush();
        b.MappingMode = CompositionMappingMode.Absolute;
        b.ColorStops.Add(_c.CreateColorGradientStop(0, Colors.Black));
        b.ColorStops.Add(_c.CreateColorGradientStop(1, Colors.Black));
        return b;
    }

    /// <summary>灵动背景: the cover's colours drifting over the theme's base, soft-edged, moving while playing. A new
    /// cover's colours cross-fade in over 1.2 s, as on the Mac.</summary>
    public void SetDynamic(IReadOnlyList<Swatch> pool, bool dark, bool moving)
    {
        _dynamic = true;
        _sea = false;
        _dark = dark;
        _moving = moving;
        var b = dark ? Rgb.DarkBase : Rgb.LightBase;
        _pair = (b, b);
        _spread = 1 + 0.45 * Math.Min(1, Rgb.Luminance(b) / Ambient.MaxLuminance);
        _root.IsVisible = false;
        if (Background is not SolidColorBrush { } bg || bg.Color != Ui(b)) Background = new SolidColorBrush(Ui(b));
        var blobs = Ambient.Blobs(pool, dark);
        var key = $"{dark}|" + string.Join(";", blobs.Select(x => $"{x.Color.Bytes}/{x.Strength:F3}"));
        if (key != _blobKey)
        {
            _blobKey = key;
            _blobs = blobs;
            NewBlobImage();
        }
        DrawBlobs();
        Render(moving);
    }

    /// <summary>A fresh layer for new colours; the old one fades out above the base as the new one fades in.</summary>
    private void NewBlobImage()
    {
        var first = _blobImage is null;
        if (_blobImage is { } old)
        {
            old.Opacity = 0;
            _ = Task.Delay(1300).ContinueWith(_ => DispatcherQueue.TryEnqueue(() => Children.Remove(old)), TaskScheduler.Default);
        }
        var image = new Image
        {
            Stretch = Stretch.Fill,
            IsHitTestVisible = false,
            Opacity = first ? 1 : 0,
            OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromSeconds(1.2) },
        };
        Children.Add(image);
        _blobImage = image;
        _blobSource = null;
        if (!first) DispatcherQueue.TryEnqueue(() => image.Opacity = 1);
    }

    private void ClearBlobs()
    {
        Children.Clear();
        _blobImage = null;
        _blobSource = null;
        _blobKey = "";
        Background = null;
        _root.IsVisible = true;
    }

    private void DrawBlobs()
    {
        float w = (float)ActualWidth, h = (float)ActualHeight;
        if (w <= 0 || h <= 0 || _blobImage is null) return;
        float qw = MathF.Ceiling(w / 4), qh = MathF.Ceiling(h / 4);
        try
        {
            var device = CanvasDevice.GetSharedDevice();
            if (_blobSource is null || _blobSource.Device != device || _blobSource.Size.Width != qw || _blobSource.Size.Height != qh)
            {
                _blobSource = new CanvasImageSource(device, qw, qh, 96);
                _blobImage.Source = _blobSource;
            }
            var t = (DateTime.Now - _start).TotalSeconds * Ambient.Intensity;
            using var shapes = new CanvasCommandList(device);
            using (var d = shapes.CreateDrawingSession())
            {
                for (var i = 0; i < _blobs.Count; i++)
                {
                    var p = Ambient.Contour(qw, qh, i, t, _blobs[i].Strength * _spread);
                    using var geometry = Path(device, p);
                    d.FillGeometry(geometry, Ui(_blobs[i].Color, 0.92));
                }
            }
            using var blur = new GaussianBlurEffect
            {
                Source = shapes,
                BlurAmount = Math.Max(qw, qh) * 0.055f * 1.6f * 0.577f,
                BorderMode = EffectBorderMode.Soft,
                Optimization = EffectOptimization.Speed,
            };
            using var ds = _blobSource.CreateDrawingSession(Colors.Transparent);
            ds.DrawImage(blur);
        }
        catch (Exception e)
        {
            // A lost device: start over on the next frame.
            _blobSource = null;
            CrashLog.Write("blobs", e);
        }
    }

    /// <summary>The ten points joined by cubics through their neighbours (BlobBackground.path).</summary>
    private static CanvasGeometry Path(CanvasDevice device, (double X, double Y)[] p)
    {
        static Vector2 V(double x, double y) => new((float)x, (float)y);
        var n = p.Length;
        using var b = new CanvasPathBuilder(device);
        b.BeginFigure(V(p[0].X, p[0].Y));
        for (var v = 0; v < n; v++)
        {
            var a = p[(v + n - 1) % n];
            var s = p[v];
            var e = p[(v + 1) % n];
            var f = p[(v + 2) % n];
            b.AddCubicBezier(V(s.X + (e.X - a.X) / 6, s.Y + (e.Y - a.Y) / 6), V(e.X - (f.X - s.X) / 6, e.Y - (f.Y - s.Y) / 6), V(e.X, e.Y));
        }
        b.EndFigure(CanvasFigureLoop.Closed);
        return CanvasGeometry.CreatePath(b);
    }

    /// <summary>Sets the colours: <paramref name="sea"/> is 随副歌变色; otherwise only 颜色一 (纯色).</summary>
    public void Set(SeaPlan plan, Rgb? solid, bool sea, bool dark, double mix)
    {
        if (_dynamic) ClearBlobs();
        _dynamic = false;
        _moving = false;
        _plan = plan;
        _sea = sea && plan.ChangeEndMs is not null;
        _dark = dark;
        if (sea) _pair = plan.Pair(dark, mix);
        else
        {
            var f = solid is { } c ? Tint.SolidSurface(c, dark, mix) : dark ? Rgb.DarkBase : Rgb.LightBase;
            _pair = (f, f);
        }
        Paint();
        Draw();
    }

    private static Color Ui(Rgb c, double alpha = 1)
    {
        var (r, g, b) = c.Bytes;
        return Color.FromArgb((byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255), r, g, b);
    }

    /// <summary>The fields themselves: own colour in the middle, a little darker toward the edges.</summary>
    private void Paint()
    {
        float w = (float)ActualWidth, h = (float)ActualHeight;
        if (w <= 0 || h <= 0) return;
        void Field(CompositionRadialGradientBrush b, Rgb centre)
        {
            b.ColorStops[0].Color = Ui(centre);
            b.ColorStops[1].Color = Ui(SeaPlan.Edge(centre, _dark));
            b.EllipseCenter = new Vector2(w * 0.5f, h * 0.46f);
            var r = Math.Max(w, h) * 0.85f;
            b.EllipseRadius = new Vector2(r, r);
        }
        Field(_field, _pair.Before);
        Field(_after, _pair.After);
        _pushOuter.Color = Ui(_pair.After.Mixed(Rgb.White, 0.55), 0);
    }

    /// <summary>Called on the player's clock: starts frame-by-frame drawing only in the seconds around the change.</summary>
    public void Tick()
    {
        if (_dynamic) return;
        var near = _sea && _plan.ChangeEndMs is { } end && Math.Abs(Position() - end) < 4000;
        Render(near);
        if (!near) Draw();
    }

    private void Render(bool on)
    {
        if (on == _rendering) return;
        _rendering = on;
        if (on) CompositionTarget.Rendering += OnRendering;
        else CompositionTarget.Rendering -= OnRendering;
    }

    private void OnRendering(object? sender, object e)
    {
        if (!_dynamic) { Draw(); return; }
        // 灵动 moves slowly: thirty frames a second are plenty.
        var now = ((RenderingEventArgs)e).RenderingTime;
        if (now - _lastBlobFrame < TimeSpan.FromMilliseconds(33)) return;
        _lastBlobFrame = now;
        DrawBlobs();
    }

    private void Draw()
    {
        float w = (float)ActualWidth, h = (float)ActualHeight;
        if (w <= 0 || h <= 0) return;
        var pos = Position();
        var covered = _sea ? _plan.Covered(pos) : 0;
        _ballVisual.IsVisible = covered > 0;
        if (covered > 0)
        {
            // The ball's soft edge: the feather follows smoothstep in sixteen stops, so it never bands.
            var full = MathF.Sqrt(w * 0.5f * (w * 0.5f) + h * 1.12f * (h * 1.12f));
            var outer = Math.Max(1, full * 1.55f * (float)covered);
            var inner = Math.Clamp((outer - full * 0.55f) / outer, 0, 0.999f);
            _ball.EllipseCenter = new Vector2(w * 0.5f, h * 1.12f);
            _ball.EllipseRadius = new Vector2(outer, outer);
            var stops = _ball.ColorStops;
            for (var k = 0; k <= 16; k++)
            {
                var f = k / 16.0;
                var stop = stops[k + 1];
                stop.Offset = covered >= 1 ? 1 : inner + (1 - inner) * (float)f;
                stop.Color = Color.FromArgb((byte)Math.Round(255 * (covered >= 1 ? 1 : 1 - f * f * (3 - 2 * f))), 0, 0, 0);
            }
        }
        var push = _sea ? _plan.PushGlow(pos) : 0;
        _pushVisual.IsVisible = push > 0.01;
        if (push > 0.01)
        {
            var reach = Math.Max(1, Math.Min(h * (0.40f + 0.06f * (float)push), w * 0.50f));
            var across = Math.Max(w * 0.42f, Math.Min(w * 0.70f, reach * 1.25f));
            var light = _pair.After.Mixed(Rgb.White, 0.55);
            _push.EllipseCenter = new Vector2(w * 0.5f, h * 1.08f);
            _push.EllipseRadius = new Vector2(across, reach);
            _pushInner.Color = Ui(light, 0.62 * push);
            _pushMid.Color = Ui(light, 0.26 * push);
        }
    }
}
