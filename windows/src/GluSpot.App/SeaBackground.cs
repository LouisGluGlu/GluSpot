using System.Numerics;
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
    private readonly ContainerVisual _blobLayer;
    private readonly List<(SpriteVisual Sprite, Ambient.Blob Blob)> _blobs = [];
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
        _blobLayer = _c.CreateContainerVisual();
        _blobLayer.RelativeSizeAdjustment = Vector2.One;
        _blobLayer.IsVisible = false;
        _root.Children.InsertAtTop(_blobLayer);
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

    /// <summary>灵动背景: the cover's colours drifting over the theme's base, soft-edged, moving while playing.</summary>
    public void SetDynamic(IReadOnlyList<Swatch> pool, bool dark, bool moving)
    {
        _dynamic = true;
        _sea = false;
        _dark = dark;
        _moving = moving;
        var b = dark ? Rgb.DarkBase : Rgb.LightBase;
        _pair = (b, b);
        _spread = 1 + 0.45 * Math.Min(1, Rgb.Luminance(b) / Ambient.MaxLuminance);
        _blobLayer.Children.RemoveAll();
        _blobs.Clear();
        foreach (var blob in Ambient.Blobs(pool, dark))
        {
            var g = _c.CreateRadialGradientBrush();
            var color = Ui(blob.Color, 0.92);
            g.ColorStops.Add(_c.CreateColorGradientStop(0, color));
            g.ColorStops.Add(_c.CreateColorGradientStop(0.45f, color));
            g.ColorStops.Add(_c.CreateColorGradientStop(1, Ui(blob.Color, 0)));
            var sprite = _c.CreateSpriteVisual();
            sprite.Brush = g;
            _blobLayer.Children.InsertAtTop(sprite);
            _blobs.Add((sprite, blob));
        }
        _blobLayer.IsVisible = true;
        _ballVisual.IsVisible = false;
        _pushVisual.IsVisible = false;
        Paint();
        DrawBlobs();
        Render(moving);
    }

    private void DrawBlobs()
    {
        float w = (float)ActualWidth, h = (float)ActualHeight;
        if (w <= 0 || h <= 0 || _blobs.Count == 0) return;
        var t = (DateTime.Now - _start).TotalSeconds * Ambient.Intensity;
        for (var i = 0; i < _blobs.Count; i++)
        {
            var (sprite, blob) = _blobs[i];
            var shape = Ambient.Shape(w, h, i, t, blob.Strength * _spread);
            // The soft edge stands in for the blur: the gradient runs a little past the contour.
            float rx = (float)shape.Rx * 1.3f, ry = (float)shape.Ry * 1.3f;
            sprite.Size = new Vector2(rx * 2, ry * 2);
            sprite.CenterPoint = new Vector3(rx, ry, 0);
            sprite.Offset = new Vector3((float)shape.X - rx, (float)shape.Y - ry, 0);
            sprite.RotationAngle = (float)shape.Turn;
        }
    }

    /// <summary>Sets the colours: <paramref name="sea"/> is 随副歌变色; otherwise only 颜色一 (纯色).</summary>
    public void Set(SeaPlan plan, Rgb? solid, bool sea, bool dark, double mix)
    {
        _dynamic = false;
        _blobLayer.IsVisible = false;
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
