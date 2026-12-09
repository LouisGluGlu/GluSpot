using System.Numerics;
using GluSpot.Core.Colors;
using GluSpot.Core.Net;
using GluSpot.Core.Settings;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using FontWeight = global::Windows.UI.Text.FontWeight;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using global::Windows.Foundation;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>The library's inks (SwiftUI's .primary / .secondary / .tint and .primary.opacity(x)): shared brushes whose
/// colours change with the theme and the cover, so everything drawn with them follows at once.</summary>
public static class Ink
{
    private static readonly Dictionary<int, SolidColorBrush> Fills = [];
    public static bool Dark { get; private set; } = true;
    public static Rgb Page { get; private set; } = Rgb.DarkBase;
    public static Rgb AccentRgb { get; private set; } = Rgb.FromHex(0x007AFF);
    public static SolidColorBrush Primary { get; } = new(Colors.White);
    public static SolidColorBrush Secondary { get; } = new(Color.FromArgb(150, 255, 255, 255));
    public static SolidColorBrush Tertiary { get; } = new(Color.FromArgb(76, 255, 255, 255));
    public static SolidColorBrush Accent { get; } = new(Color.FromArgb(255, 0, 122, 255));
    public static SolidColorBrush White { get; } = new(Colors.White);
    public static event Action? Changed;

    public static Color Ui(Rgb c, double alpha = 1)
    {
        var (r, g, b) = c.Bytes;
        return Color.FromArgb((byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255), r, g, b);
    }

    /// <summary>.primary at <paramref name="percent"/> % (hover 5, lens 10, rows 7 and 13…).</summary>
    public static SolidColorBrush Fill(int percent)
    {
        if (!Fills.TryGetValue(percent, out var b))
        {
            b = new SolidColorBrush(Mix(percent));
            Fills[percent] = b;
        }
        return b;
    }

    private static Color Mix(int percent)
    {
        var a = (byte)Math.Round(percent * 2.55);
        return Dark ? Color.FromArgb(a, 255, 255, 255) : Color.FromArgb(a, 0, 0, 0);
    }

    public static void Set(bool dark, Rgb page, Rgb accent)
    {
        Dark = dark;
        Page = page;
        AccentRgb = accent;
        Primary.Color = dark ? Colors.White : Color.FromArgb(255, 0, 0, 0);
        // .secondary and .tertiary on macOS: the label colour at about 55 % and 25 %.
        Secondary.Color = dark ? Color.FromArgb(140, 235, 235, 245) : Color.FromArgb(128, 60, 60, 67);
        Tertiary.Color = dark ? Color.FromArgb(72, 235, 235, 245) : Color.FromArgb(64, 60, 60, 67);
        Accent.Color = Ui(accent);
        foreach (var (p, b) in Fills) b.Color = Mix(p);
        Changed?.Invoke();
    }
}

/// <summary>Liquid Glass as far as WinUI goes, drawn by hand rather than with the system's acrylic: what is behind
/// (the page, the covers) blurred and made more vivid, a light veil, a sheen from the top, and a rim lit on the
/// upper-left and lower-right edges as the Mac's glass is. No lensing at the edges: WinUI's compositor runs no
/// custom shaders.</summary>
public static class Glass
{
    private static readonly List<WeakReference<Border>> All = [];
    private static CompositionEffectFactory? _factory;

    static Glass() => Ink.Changed += Restyle;

    /// <summary>界面风格 Fluent: Windows' own card (acrylic fill, the system's stroke, corners no rounder than 8)
    /// in place of the hand-drawn glass.</summary>
    public static bool Fluent
    {
        get => _fluent ??= App.Settings.GetString(SettingKeys.UiStyle) == "fluent";
        set
        {
            _fluent = value;
            Restyle();
            StyleChanged?.Invoke();
        }
    }
    private static bool? _fluent;

    /// <summary>界面风格 changed: shapes drawn outside <see cref="Make"/> (the tab lens…) follow it.</summary>
    public static event Action? StyleChanged;

    /// <summary>A glass shape around <paramref name="child"/>; <paramref name="tint"/> is laid over it (the play bar's
    /// cover colour at 25 %).</summary>
    public static Border Make(UIElement? child, double radius, Color? tint = null)
    {
        var layers = new Grid();
        var host = new Border { CornerRadius = new CornerRadius(radius), IsHitTestVisible = false };
        var sheen = new Border { CornerRadius = new CornerRadius(radius), IsHitTestVisible = false };
        var inner = new Border { CornerRadius = new CornerRadius(radius), Child = child };
        if (tint is { } t) inner.Background = new SolidColorBrush(t);
        layers.Children.Add(host);
        layers.Children.Add(sheen);
        layers.Children.Add(inner);
        var b = new Border
        {
            CornerRadius = new CornerRadius(radius),
            BorderThickness = new Thickness(1),
            Child = layers,
            Tag = radius,
        };
        Frost(host, (float)Math.Max(0, radius - 1));
        Paint(b);
        All.Add(new WeakReference<Border>(b));
        return b;
    }

    /// <summary>Changes the tint laid over a glass made by <see cref="Make"/>.</summary>
    public static void SetTint(Border glass, Color? tint)
    {
        if (glass.Child is Grid { Children.Count: 3 } g && g.Children[2] is Border inner)
            inner.Background = tint is { } t ? new SolidColorBrush(t) : null;
    }

    /// <summary>The frosted backdrop: a sprite in <paramref name="host"/> painted with the blurred, saturated backdrop
    /// and the veil, clipped to the rounded shape.</summary>
    private static void Frost(Border host, float radius)
    {
        var c = ElementCompositionPreview.GetElementVisual(host).Compositor;
        _factory ??= c.CreateEffectFactory(new Microsoft.Graphics.Canvas.Effects.CompositeEffect
        {
            Mode = Microsoft.Graphics.Canvas.CanvasComposite.SourceOver,
            Sources =
            {
                new Microsoft.Graphics.Canvas.Effects.SaturationEffect
                {
                    Saturation = 1.45f,
                    Source = new Microsoft.Graphics.Canvas.Effects.GaussianBlurEffect
                    {
                        BlurAmount = 9,
                        BorderMode = Microsoft.Graphics.Canvas.Effects.EffectBorderMode.Hard,
                        Source = new CompositionEffectSourceParameter("backdrop"),
                    },
                },
                new Microsoft.Graphics.Canvas.Effects.ColorSourceEffect { Name = "Veil", Color = Colors.Transparent },
            },
        }, new[] { "Veil.Color" });
        var brush = _factory.CreateBrush();
        brush.SetSourceParameter("backdrop", c.CreateBackdropBrush());
        var sprite = c.CreateSpriteVisual();
        var geo = c.CreateRoundedRectangleGeometry();
        geo.CornerRadius = new Vector2(radius, radius);
        // The rounded shape as a drawn (anti-aliased) mask: a geometric clip cuts hard, stair-stepped corners.
        var shape = c.CreateShapeVisual();
        var fill = c.CreateSpriteShape(geo);
        fill.FillBrush = c.CreateColorBrush(Colors.White);
        shape.Shapes.Add(fill);
        var surface = c.CreateVisualSurface();
        surface.SourceVisual = shape;
        var mask = c.CreateSurfaceBrush(surface);
        mask.Stretch = CompositionStretch.None;
        mask.HorizontalAlignmentRatio = 0;
        mask.VerticalAlignmentRatio = 0;
        var masked = c.CreateMaskBrush();
        masked.Source = brush;
        masked.Mask = mask;
        sprite.Brush = masked;
        ElementCompositionPreview.SetElementChildVisual(host, sprite);
        host.Tag = brush;
        void Fit(Size s)
        {
            var v = new Vector2((float)s.Width, (float)s.Height);
            sprite.Size = v;
            geo.Size = v;
            shape.Size = v;
            surface.SourceSize = v;
        }
        Fit(new Size(host.ActualWidth, host.ActualHeight));
        host.SizeChanged += (_, e) => Fit(e.NewSize);
        // A glass whose corners change (a bar growing into the phone's taller form) keeps its frost inside them.
        host.RegisterPropertyChangedCallback(Border.CornerRadiusProperty, (_, _) =>
            geo.CornerRadius = new Vector2((float)host.CornerRadius.TopLeft, (float)host.CornerRadius.TopLeft));
    }

    /// <summary>New corners for a glass made by <see cref="Make"/>.</summary>
    private static readonly List<(WeakReference<FrameworkElement> E, double Glass, double Fluent)> _rounded = [];

    /// <summary>One corner rule for everything that sits inside glass: under 玻璃 a capsule or circle
    /// (<paramref name="glass"/> &lt; 0: half the height, kept as the size changes), under Fluent Windows 11's small
    /// corner (<paramref name="fluent"/>, 4 inside the cards' 8). Follows a change of 界面风格.</summary>
    public static T Round<T>(T e, double glass, double fluent = 4) where T : FrameworkElement
    {
        if (_rounded.Count == 0) StyleChanged += Reround;
        _rounded.RemoveAll(x => !x.E.TryGetTarget(out var t) || ReferenceEquals(t, e));
        _rounded.Add((new WeakReference<FrameworkElement>(e), glass, fluent));
        Apply(e, glass, fluent);
        if (glass < 0) e.SizeChanged += (_, _) => { if (!Fluent) Apply(e, glass, fluent); };
        return e;
    }

    private static void Reround()
    {
        _rounded.RemoveAll(x => !x.E.TryGetTarget(out _));
        foreach (var (w, g, f) in _rounded) if (w.TryGetTarget(out var e)) Apply(e, g, f);
    }

    private static void Apply(FrameworkElement e, double glass, double fluent)
    {
        var r = new CornerRadius(Fluent ? fluent : glass >= 0 ? glass : Math.Max(0, e.ActualHeight / 2));
        switch (e)
        {
            case Control c: c.CornerRadius = r; break;
            case Border b: b.CornerRadius = r; break;
            case Grid g: g.CornerRadius = r; break;
            case StackPanel sp: sp.CornerRadius = r; break;
            case ContentPresenter cp: cp.CornerRadius = r; break;
        }
    }

    public static void SetRadius(Border glass, double radius)
    {
        glass.Tag = radius;
        Paint(glass);
    }

    private static void Paint(Border b)
    {
        var dark = Ink.Dark;
        var fluent = Fluent;
        var r = new CornerRadius(fluent ? Math.Min(8, (double)(b.Tag ?? 8.0)) : (double)(b.Tag ?? 8.0));
        b.CornerRadius = r;
        // Inside the 1 px rim the corners are 1 smaller (concentric). The full radius there was more than half the inner
        // height of a capsule, and its overlapping corners clipped the tab lens with a bright hairline.
        var inside = new CornerRadius(Math.Max(0, r.TopLeft - 1));
        if (b.Child is Grid { Children.Count: 3 } layers)
            foreach (var c in layers.Children) if (c is Border l) l.CornerRadius = inside;
        if (fluent)
        {
            if (b.Child is Grid { Children.Count: 3 } fl)
            {
                fl.Children[0].Visibility = Visibility.Collapsed;
                fl.Children[1].Visibility = Visibility.Collapsed;
            }
            var res = Application.Current.Resources;
            b.Background = new AcrylicBrush
            {
                TintColor = dark ? Color.FromArgb(255, 44, 44, 44) : Color.FromArgb(255, 252, 252, 252),
                TintOpacity = dark ? 0.15 : 0,
                TintLuminosityOpacity = dark ? 0.96 : 0.85,
                FallbackColor = dark ? Color.FromArgb(255, 44, 44, 44) : Color.FromArgb(255, 249, 249, 249),
            };
            b.BorderBrush = res.TryGetValue("SurfaceStrokeColorFlyoutBrush", out var stroke) && stroke is Brush sb ? sb
                : new SolidColorBrush(dark ? Color.FromArgb(51, 0, 0, 0) : Color.FromArgb(15, 0, 0, 0));
            return;
        }
        b.Background = null;
        if (b.Child is Grid { Children.Count: 3 } g)
        {
            g.Children[0].Visibility = Visibility.Visible;
            g.Children[1].Visibility = Visibility.Visible;
            if (g.Children[0] is Border { Tag: CompositionEffectBrush brush })
                brush.Properties.InsertColor("Veil.Color", dark ? Color.FromArgb(34, 18, 18, 22) : Color.FromArgb(40, 255, 255, 255));
            if (g.Children[1] is Border sheen)
            {
                var top = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0, 1) };
                top.GradientStops.Add(new GradientStop { Offset = 0, Color = Color.FromArgb((byte)(dark ? 22 : 60), 255, 255, 255) });
                top.GradientStops.Add(new GradientStop { Offset = 0.55, Color = Color.FromArgb(0, 255, 255, 255) });
                sheen.Background = top;
            }
        }
        // Lit where light would catch a rounded edge: upper left strongly, lower right softly; dim between.
        var rim = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(1, 1) };
        rim.GradientStops.Add(new GradientStop { Offset = 0, Color = Color.FromArgb((byte)(dark ? 110 : 255), 255, 255, 255) });
        rim.GradientStops.Add(new GradientStop { Offset = 0.35, Color = Color.FromArgb((byte)(dark ? 26 : 70), 255, 255, 255) });
        rim.GradientStops.Add(new GradientStop { Offset = 0.65, Color = dark ? Color.FromArgb(18, 255, 255, 255) : Color.FromArgb(22, 0, 0, 0) });
        rim.GradientStops.Add(new GradientStop { Offset = 1, Color = Color.FromArgb((byte)(dark ? 70 : 190), 255, 255, 255) });
        b.BorderBrush = rim;
    }

    public static void Restyle()
    {
        All.RemoveAll(w => !w.TryGetTarget(out _));
        foreach (var w in All) if (w.TryGetTarget(out var b)) Paint(b);
    }
}

/// <summary>A soft shadow under a rounded shape: a composition drop shadow cast by a black rounded rectangle drawn in
/// <paramref name="host"/>, which sits behind the opaque thing that should seem to cast it.</summary>
public static class Shade
{
    public static SpriteVisual Under(FrameworkElement host, float radius, float blur, float opacity, float dy, Color? color = null)
    {
        var c = ElementCompositionPreview.GetElementVisual(host).Compositor;
        // The shadow takes its shape from a mask drawn anti-aliased, half a pixel inside the thing over it; the visual
        // itself draws nothing. (A black shape visual casting it had a stair-stepped edge, which showed as square dark
        // corners round a cover, and through a cover that is see-through, as those further back in a pile are.)
        var sprite = c.CreateSpriteVisual();
        sprite.Brush = c.CreateColorBrush(Colors.Transparent);
        sprite.Offset = new Vector3(Inset, Inset, 0);
        var shadow = c.CreateDropShadow();
        shadow.BlurRadius = blur;
        shadow.Opacity = opacity;
        shadow.Offset = new Vector3(0, dy, 0);
        shadow.Color = color ?? Colors.Black;
        shadow.Mask = Corner(c, radius);
        sprite.Shadow = shadow;
        ElementCompositionPreview.SetElementChildVisual(host, sprite);
        void Fit(Size s) => sprite.Size = Vector2.Max(Vector2.Zero, new Vector2((float)s.Width, (float)s.Height) - new Vector2(2 * Inset));
        Fit(new Size(host.ActualWidth, host.ActualHeight));
        host.SizeChanged += (_, e) => Fit(e.NewSize);
        return sprite;
    }

    private const float Inset = 0.5f, Detail = 3;
    private static Microsoft.UI.Composition.CompositionGraphicsDevice? _device;
    private static readonly Dictionary<float, CompositionSurfaceBrush> Corners = [];

    /// <summary>A black rounded rectangle of any size: a nine-grid over one drawn corner (at three times the detail, so
    /// its edge stays soft at any display scale).</summary>
    private static CompositionBrush Corner(Compositor c, float radius)
    {
        var r = Math.Max(0, radius - Inset);
        var nine = c.CreateNineGridBrush();
        if (!Corners.TryGetValue(r, out var source))
        {
            var side = (float)Math.Ceiling(2 * r * Detail) + 2;
            try
            {
                var device = Microsoft.Graphics.Canvas.CanvasDevice.GetSharedDevice();
                _device ??= Microsoft.Graphics.Canvas.UI.Composition.CanvasComposition.CreateCompositionGraphicsDevice(c, device);
                var surface = _device.CreateDrawingSurface(new Size(side, side), Microsoft.Graphics.DirectX.DirectXPixelFormat.B8G8R8A8UIntNormalized,
                    Microsoft.Graphics.DirectX.DirectXAlphaMode.Premultiplied);
                using (var ds = Microsoft.Graphics.Canvas.UI.Composition.CanvasComposition.CreateDrawingSession(surface))
                {
                    ds.Clear(Colors.Transparent);
                    ds.FillRoundedRectangle(0, 0, side, side, r * Detail, r * Detail, Colors.Black);
                }
                source = c.CreateSurfaceBrush(surface);
                source.Stretch = CompositionStretch.Fill;
                Corners[r] = source;
            }
            catch (Exception e)
            {
                CrashLog.Write("shade", e);
                return c.CreateColorBrush(Colors.Black);
            }
        }
        nine.Source = source;
        nine.SetInsets(r * Detail);
        nine.SetInsetScales(1 / Detail);
        return nine;
    }
}

/// <summary>A cover from the network at a size, rounded; grey with a note until it comes (the Mac's CoverImage).</summary>
public sealed partial class CoverView : Grid
{
    private readonly Border _shadowHost = new();
    private readonly Border _placeholder;
    private readonly Border _image;
    private readonly ImageBrush _brush = new() { Stretch = Stretch.UniformToFill };
    private SpriteVisual? _shadow;
    private string _url = "";
    private int _px;
    private double _radius;

    public CoverView(double radius = 8, int px = 300)
    {
        _radius = radius;
        _px = px;
        _placeholder = new Border
        {
            CornerRadius = new CornerRadius(radius),
            Background = Ink.Fill(15),
            Child = Icons.Make("musical-note", 14, Ink.Tertiary),
        };
        _image = new Border { CornerRadius = new CornerRadius(radius), Background = _brush, Opacity = 0, OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(200) } };
        Children.Add(_shadowHost);
        Children.Add(_placeholder);
        Children.Add(_image);
        _brush.ImageOpened += (_, _) =>
        {
            _image.Opacity = 1;
            if (_shadow is not null) _shadow.IsVisible = true;
        };
        SizeChanged += (_, e) =>
        {
            // Small covers need no more than the note at a size of their own.
            if (_placeholder.Child is IconView f) f.Size = Math.Clamp(e.NewSize.Width * 0.3, 10, 34);
        };
    }

    public CoverView(string url, double radius = 8, int px = 300) : this(radius, px) => Url = url;

    public double Radius
    {
        get => _radius;
        set
        {
            _radius = value;
            _placeholder.CornerRadius = _image.CornerRadius = new CornerRadius(value);
        }
    }

    /// <summary>A shadow under the cover, shown once the picture has come.</summary>
    public void WithShadow(float blur, float opacity, float dy)
    {
        _shadow ??= Shade.Under(_shadowHost, (float)_radius, blur, opacity, dy);
        var s = (DropShadow)_shadow.Shadow;
        s.BlurRadius = blur;
        s.Opacity = opacity;
        s.Offset = new Vector3(0, dy, 0);
        _shadow.IsVisible = _image.Opacity > 0;
    }

    public string Url
    {
        get => _url;
        set
        {
            if (value == _url) return;
            _url = value;
            _image.Opacity = 0;
            if (_shadow is not null) _shadow.IsVisible = false;
            _brush.ImageSource = Uri.TryCreate(Art.Sized(value, _px), UriKind.Absolute, out var u)
                ? new BitmapImage(u) { DecodePixelWidth = _px, DecodePixelType = DecodePixelType.Logical }
                : null;
        }
    }
}

/// <summary>Telling a mouse wheel from a touchpad: the Mac's hasPreciseScrollingDeltas. A wheel moves in notches of
/// 120; a touchpad sends small steps (or says what it is).</summary>
public static class Wheel
{
    public static bool Precise(Microsoft.UI.Input.PointerPoint p) =>
        p.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Touchpad || p.Properties.MouseWheelDelta % 120 != 0;

    /// <summary>A mouse wheel that began scrolling the page on an empty part keeps scrolling the page for 3 s after its
    /// last notch, even over a row of covers; a sideways drag or a click on a cover gives the wheel back to the covers.</summary>
    private static long _pageUntil;
    private static double _aim = double.NaN;
    private static ScrollViewer? _aimed;
    private static long _aimedAt;

    public static bool PageHeld => Environment.TickCount64 < _pageUntil;
    public static void HoldPage() => _pageUntil = Environment.TickCount64 + 3000;
    public static void Release() => _pageUntil = 0;

    /// <summary>One notch of the page, animated; quick notches add up instead of restarting from where the page is.</summary>
    public static void Page(ScrollViewer page, double delta)
    {
        var now = Environment.TickCount64;
        var from = _aimed == page && now - _aimedAt < 400 && !double.IsNaN(_aim) ? _aim : page.VerticalOffset;
        _aim = Math.Clamp(from - delta, 0, page.ScrollableHeight);
        _aimed = page;
        _aimedAt = now;
        page.ChangeView(null, _aim, null, false);
        HoldPage();
    }
}

/// <summary>Small helpers for building pages in code.</summary>
public static class Ui
{
    /// <summary>The nearest <typeparamref name="T"/> above <paramref name="e"/>, not counting itself.</summary>
    public static T? Ancestor<T>(DependencyObject e) where T : DependencyObject
    {
        for (var p = VisualTreeHelper.GetParent(e); p is not null; p = VisualTreeHelper.GetParent(p))
            if (p is T t) return t;
        return null;
    }

    public static TextBlock Text(string text, double size, FontWeight? weight = null, Brush? ink = null, int lines = 1)
    {
        var t = new TextBlock
        {
            Text = text,
            FontSize = size,
            FontWeight = weight ?? FontWeights.Normal,
            Foreground = ink ?? Ink.Primary,
            FontFamily = Fonts.Ui ?? FontFamily.XamlAutoFontFamily,
            TextTrimming = TextTrimming.CharacterEllipsis,
            TextWrapping = lines == 1 ? TextWrapping.NoWrap : TextWrapping.WrapWholeWords,
            MaxLines = lines,
            IsTextScaleFactorEnabled = false,
        };
        return t;
    }

    public static FontWeight Heavy => FontWeights.Bold;
    public static FontWeight Semi => FontWeights.SemiBold;
    public static FontWeight Medium => FontWeights.Medium;

    /// <summary>SwiftUI's CardPress: a quick spring down to 96 % while pressed; <paramref name="tap"/> on release.</summary>
    public static T Pressable<T>(T e, Action tap) where T : FrameworkElement
    {
        var down = false;
        Springy(e);
        e.PointerPressed += (_, p) => { if (p.GetCurrentPoint(e).Properties.IsLeftButtonPressed) down = true; };
        e.PointerReleased += (_, _) =>
        {
            if (!down) return;
            down = false;
            tap();
        };
        e.PointerCanceled += (_, _) => down = false;
        e.PointerCaptureLost += (_, _) => down = false;
        e.PointerExited += (_, _) => down = false;
        return e;
    }

    /// <summary>The Mac's CardPress on anything, buttons included (their own handling marks the pointer events
    /// handled, so these listen to handled ones too): 96 % while held, back on .appleBouncy.
    /// Through the element's own Scale, so OpacityTransition and the like still work on it.</summary>
    public static T Springy<T>(T e, float pressed = 0.96f) where T : UIElement
    {
        var down = false;
        // CardPress: down and back on .appleBouncy, both ways (a calm settle, not a wobble).
        void To(float s)
        {
            if (e is FrameworkElement f) f.CenterPoint = new Vector3((float)f.ActualWidth / 2, (float)f.ActualHeight / 2, 0);
            Motion.To(e, "Scale", new Vector3(s, s, 1), Motion.Bouncy);
        }
        void Up() { if (!down) return; down = false; To(1); }
        e.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, p) =>
        {
            if (!p.GetCurrentPoint(e).Properties.IsLeftButtonPressed) return;
            down = true;
            To(pressed);
        }), true);
        e.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler((_, _) => Up()), true);
        e.AddHandler(UIElement.PointerCanceledEvent, new PointerEventHandler((_, _) => Up()), true);
        e.AddHandler(UIElement.PointerCaptureLostEvent, new PointerEventHandler((_, _) => Up()), true);
        e.AddHandler(UIElement.PointerExitedEvent, new PointerEventHandler((_, _) => Up()), true);
        return e;
    }

    /// <summary>Hover lights <paramref name="e"/> with .primary at <paramref name="percent"/> %.</summary>
    public static void Hover(Panel e, int percent, Func<bool>? keep = null)
    {
        e.Background ??= new SolidColorBrush(Colors.Transparent);
        e.BackgroundTransition ??= new BrushTransition { Duration = TimeSpan.FromMilliseconds(150) };
        e.PointerEntered += (_, _) => { if (keep?.Invoke() != true) e.Background = Ink.Fill(percent); };
        e.PointerExited += (_, _) => { if (keep?.Invoke() != true) e.Background = new SolidColorBrush(Colors.Transparent); };
    }

    /// <summary>A text box with none of its own chrome (no fill, no focus underline): the glass around it is the field.</summary>
    public static TextBox Bare(TextBox t)
    {
        var clear = new SolidColorBrush(Colors.Transparent);
        foreach (var key in new[]
        {
            "TextControlBackground", "TextControlBackgroundPointerOver", "TextControlBackgroundFocused", "TextControlBackgroundDisabled",
            "TextControlBorderBrush", "TextControlBorderBrushPointerOver", "TextControlBorderBrushFocused", "TextControlBorderBrushDisabled",
        })
            t.Resources[key] = clear;
        t.Resources["TextControlBorderThemeThickness"] = new Thickness(0);
        t.Resources["TextControlBorderThemeThicknessFocused"] = new Thickness(0);
        t.Resources["TextControlForeground"] = t.Resources["TextControlForegroundPointerOver"] = t.Resources["TextControlForegroundFocused"] = Ink.Primary;
        t.Resources["TextControlPlaceholderForeground"] = t.Resources["TextControlPlaceholderForegroundPointerOver"] = t.Resources["TextControlPlaceholderForegroundFocused"] = Ink.Tertiary;
        t.Resources["TextControlSelectionHighlightColor"] = Ink.Accent;
        t.BorderThickness = new Thickness(0);
        t.Background = clear;
        t.CornerRadius = new CornerRadius(0);
        t.MinHeight = 0;
        // Its own clear button too: the fields that want one draw it (and it stood beside theirs).
        t.Loaded += (_, _) => NoDelete(t);
        return t;
    }

    private static void NoDelete(DependencyObject e)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(e); i++)
        {
            var c = VisualTreeHelper.GetChild(e, i);
            if (c is FrameworkElement { Name: "DeleteButton" } f) { f.MaxWidth = 0; f.IsHitTestVisible = false; return; }
            NoDelete(c);
        }
    }

    /// <summary>Switches and sliders in the app's accent (.tint), not the system's.</summary>
    public static void Tinted(Control c)
    {
        foreach (var key in new[]
        {
            "ToggleSwitchFillOn", "ToggleSwitchFillOnPointerOver", "ToggleSwitchFillOnPressed", "ToggleSwitchStrokeOn",
            "SliderTrackValueFill", "SliderTrackValueFillPointerOver", "SliderTrackValueFillPressed",
            "SliderThumbBackground", "SliderThumbBackgroundPointerOver", "SliderThumbBackgroundPressed",
        })
            c.Resources[key] = Ink.Accent;
    }

    public static Microsoft.UI.Xaml.Shapes.Path Glyph(IslandGlyphs.Kind kind, double size, Brush ink) =>
        new() { Data = IslandGlyphs.Build(kind, size), Fill = ink, Width = size, Height = size };

    /// <summary>SF Symbols' forward.fill / backward.fill: two rounded triangles side by side.</summary>
    public static Microsoft.UI.Xaml.Shapes.Path Twin(bool forward, double size, Brush ink)
    {
        var g = new PathGeometry();
        double h = size * 0.78, w = size * 0.5, top = (size - h) / 2;
        for (var k = 0; k < 2; k++)
        {
            var x0 = k * w;
            Point P(double x, double y) => new(forward ? x0 + x : size - (x0 + x), top + y);
            var f = new PathFigure { StartPoint = P(0, 0.08 * h), IsClosed = true, IsFilled = true };
            f.Segments.Add(new LineSegment { Point = P(w * 0.94, h * 0.44) });
            f.Segments.Add(new BezierSegment { Point1 = P(w * 1.02, h * 0.48), Point2 = P(w * 1.02, h * 0.52), Point3 = P(w * 0.94, h * 0.56) });
            f.Segments.Add(new LineSegment { Point = P(0, 0.92 * h) });
            g.Figures.Add(f);
        }
        return new Microsoft.UI.Xaml.Shapes.Path { Data = g, Fill = ink, Width = size, Height = size };
    }

    /// <summary>The platforms' own colours (Brand in the Apple app).</summary>
    public static readonly Color Netease = Color.FromArgb(255, 236, 65, 65);
    public static readonly Color Qq = Color.FromArgb(255, 48, 194, 125);
    public static readonly Color GluSpot = Color.FromArgb(255, 255, 149, 0);

    /// <summary>Which platform a block comes from (PlatformTag).</summary>
    public static Border Tag(string account) => new()
    {
        Background = new SolidColorBrush(account == "local" ? GluSpot : account.StartsWith("qq:", StringComparison.Ordinal) ? Qq : Netease),
        CornerRadius = new CornerRadius(6),
        Padding = new Thickness(6, 2, 6, 2),
        VerticalAlignment = VerticalAlignment.Center,
        Child = Text(account == "local" ? "GluSpot" : account.StartsWith("qq:", StringComparison.Ordinal) ? "QQ 音乐" : "网易云", 11, FontWeights.Bold, Ink.White),
    };

    /// <summary>The platforms a song or list comes from, as small lettered badges (Marks).</summary>
    public static StackPanel Marks(string[] platforms)
    {
        var look = new Dictionary<string, (string, Color)>
        {
            ["netease"] = ("网", Netease), ["qq"] = ("Q", Qq), ["apple"] = ("A", Color.FromArgb(255, 250, 46, 71)),
            ["kugou"] = ("酷", Color.FromArgb(255, 43, 163, 250)), ["soda"] = ("汽", Color.FromArgb(255, 0x2A, 0x2A, 0x2E)),
            ["kuwo"] = ("我", Color.FromArgb(255, 0xFF, 0x8A, 0x00)), ["spotify"] = ("S", Color.FromArgb(255, 0x1D, 0xB9, 0x54)),
            ["file"] = ("文", Color.FromArgb(255, 0x8E, 0x8E, 0x93)),
        };
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = -6, VerticalAlignment = VerticalAlignment.Center };
        foreach (var p in platforms.Take(4))
        {
            var (l, c) = look.TryGetValue(p, out var x) ? x : ("G", GluSpot);
            row.Children.Add(new Border
            {
                Width = 18, Height = 18, CornerRadius = new CornerRadius(5.5), Background = new SolidColorBrush(c),
                Child = new TextBlock { Text = l, FontSize = 10, FontWeight = FontWeights.Black, Foreground = Ink.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            });
        }
        return row;
    }

    /// <summary>A glass button with a glyph and a label (返回, 编辑首页…).</summary>
    public static Border GlassButton(string glyph, string label, Action tap, double height = 38, string? tip = null)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center, Padding = new Thickness(14, 0, 18, 0) };
        if (glyph.Length > 0) row.Children.Add(Icons.Make(glyph, 15));
        if (label.Length > 0) row.Children.Add(Text(label, 14, FontWeights.SemiBold));
        var hit = new Grid { Background = new SolidColorBrush(Colors.Transparent), Height = height };
        hit.Children.Add(row);
        var b = Glass.Make(hit, height / 2);
        b.HorizontalAlignment = HorizontalAlignment.Left;
        if (tip is not null) ToolTipService.SetToolTip(b, tip);
        Pressable(b, tap);
        return b;
    }

    /// <summary>A plain button in the Mac's bordered style: a soft fill, rounded, glyph and text.</summary>
    public static Button Bordered(string glyph, string label, Action tap, bool prominent = false)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        if (glyph.Length > 0) row.Children.Add(Icons.Make(glyph, 13, prominent ? Ink.White : Ink.Primary));
        if (label.Length > 0) row.Children.Add(new TextBlock { Text = label, FontSize = 13 });
        var b = new Button { Content = row, CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 6, 12, 6) };
        Springy(b);
        if (prominent)
        {
            b.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
            b.Background = Ink.Accent;
        }
        b.Click += (_, _) => tap();
        return b;
    }
}

/// <summary>A text button as the Mac draws one (.buttonStyle(.plain) in accent): only the words, dimmed while hovered
/// or held. In place of WinUI's HyperlinkButton, whose template put a pill behind soft-looking text.</summary>
public sealed partial class TextLink : Grid
{
    private readonly TextBlock _text;

    public TextLink(string text, Brush ink, Action tap, double size = 14, FontWeight? weight = null)
    {
        _text = Ui.Text(text, size, weight ?? FontWeights.Medium, ink);
        Background = new SolidColorBrush(Colors.Transparent);
        Padding = new Thickness(6, 4, 6, 4);
        VerticalAlignment = VerticalAlignment.Center;
        Children.Add(_text);
        _text.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(120) };
        PointerEntered += (_, _) => _text.Opacity = 0.7;
        PointerExited += (_, _) => _text.Opacity = 1;
        Ui.Pressable(this, tap);
    }

    public string Text { get => _text.Text; set => _text.Text = value; }
}

/// <summary>A resting shape where something is still loading, breathing softly (Skeleton / SkeletonRows).</summary>
public sealed partial class SkeletonRows : Grid
{
    public SkeletonRows(int count, bool cat = true)
    {
        var col = new StackPanel { Spacing = 16, Padding = new Thickness(20, 0, 20, 0) };
        for (var i = 0; i < count; i++)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
            row.Children.Add(Bone(46, 46, 8));
            var lines = new StackPanel { Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
            lines.Children.Add(Bone(130 + i * 37 % 90, 13, 6));
            lines.Children.Add(Bone(70 + i * 23 % 60, 10, 5));
            row.Children.Add(lines);
            col.Children.Add(row);
        }
        Children.Add(col);
        if (cat)
        {
            var s = count < 4 ? 40 : 84;
            Children.Add(new CatLoader { Width = s, Height = s, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, count < 4 ? 24 : 150, 0, 0) });
        }
        // Only the placeholders breathe; the cat over them stays as it is.
        Panel? home = null;
        Loaded += (_, _) =>
        {
            Skeleton.Breathe(col);
            home = Parent as Panel;
        };
        // Taken away for what loaded: that rises into its place instead of popping in (not when the page itself went).
        Unloaded += (_, _) =>
        {
            if (home is null || home.Children.Contains(this) || home.XamlRoot is null) return;
            Motion.Reveal(home.Children);
        };
    }

    private static Border Bone(double w, double h, double r) => new() { Width = w, Height = h, CornerRadius = new CornerRadius(r), Background = Ink.Fill(Skeleton.Most) };
}

/// <summary>The breathing of a resting shape (Skeleton): its fill goes from 3 % to 11 % of the ink and back, on a sine,
/// once every 1.75 s (0.07 + 0.04·sin(3.6 t)). Shapes are filled at 11 %; this moves their opacity.</summary>
public static class Skeleton
{
    public const int Most = 11;
    private const float Least = 3f / Most;

    public static void Breathe(UIElement e)
    {
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var sine = c.CreateCubicBezierEasingFunction(new System.Numerics.Vector2(0.37f, 0), new System.Numerics.Vector2(0.63f, 1));
        var a = c.CreateScalarKeyFrameAnimation();
        a.InsertKeyFrame(0, 1);
        a.InsertKeyFrame(0.5f, Least, sine);
        a.InsertKeyFrame(1, 1, sine);
        a.Duration = TimeSpan.FromSeconds(2 * Math.PI / 3.6);
        a.IterationBehavior = AnimationIterationBehavior.Forever;
        a.Target = "Opacity";
        e.StartAnimation(a);
    }
}

/// <summary>Up to three covers stacked, the back ones smaller, higher and fainter (StackedCovers).</summary>
public sealed partial class StackedCovers : Grid
{
    public StackedCovers(IReadOnlyList<string> arts, double side)
    {
        Width = side;
        Height = side;
        var n = Math.Min(3, arts.Count);
        for (var i = n - 1; i >= 0; i--)
        {
            var scale = 0.86 - i * 0.07;
            var c = new CoverView(arts[i], 14, 400)
            {
                Width = side,
                Height = side,
                Opacity = 1 - i * 0.22,
                RenderTransformOrigin = new global::Windows.Foundation.Point(0.5, 0.5),
                RenderTransform = new CompositeTransform { ScaleX = scale, ScaleY = scale, TranslateY = side * (0.07 - i * 0.075) },
            };
            Children.Add(c);
        }
    }
}

/// <summary>MacSeekBar's track: a capsule 5 high, 7 under the pointer, 10 while dragged, moving between them on
/// SwiftUI's .snappy; the played part in the page's ink. The dot is where the sea changes colour: once the song
/// passes it the played part takes that colour over 1.3 s. Dragging only seeks when it lets go.</summary>
public sealed partial class SeekTrack : Grid
{
    private readonly Border _track = new() { CornerRadius = new CornerRadius(5), VerticalAlignment = VerticalAlignment.Center };
    private readonly Border _fill = new()
    {
        CornerRadius = new CornerRadius(5), VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left,
        BackgroundTransition = new BrushTransition { Duration = TimeSpan.FromSeconds(1.3) },
    };
    private readonly Border _dot = new()
    {
        Width = 9, Height = 9, CornerRadius = new CornerRadius(4.5), BorderThickness = new Thickness(1.5),
        VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left, Visibility = Visibility.Collapsed,
        IsHitTestVisible = false,
    };
    private double _fraction;
    private double? _drag;
    private bool _over;
    private double? _marker;
    private Color _markerColor;
    private bool? _passed;
    // The thickness and its speed, stepped once a frame while it moves.
    private double _thick = 5, _speed;
    private bool _framed;
    private DateTime _stepAt;

    /// <summary>Where the drag let go, 0 to 1.</summary>
    public event Action<double>? Seeked;
    /// <summary>The fraction shown while dragging, for the times beside the bar.</summary>
    public event Action<double>? Dragging;

    public SeekTrack()
    {
        Height = 24;
        Background = new SolidColorBrush(Colors.Transparent);
        Children.Add(_track);
        Children.Add(_fill);
        Children.Add(_dot);
        Paint();
        Ink.Changed += () => { _passed = null; Paint(); };
        SizeChanged += (_, _) => Lay();
        PointerEntered += (_, _) => { _over = true; Lay(); };
        PointerExited += (_, _) => { _over = false; Lay(); };
        PointerPressed += (_, e) =>
        {
            CapturePointer(e.Pointer);
            _drag = At(e);
            Dragging?.Invoke(_drag.Value);
            Lay();
        };
        PointerMoved += (_, e) =>
        {
            if (_drag is null) return;
            _drag = At(e);
            Dragging?.Invoke(_drag.Value);
            Lay();
        };
        PointerReleased += (_, e) =>
        {
            if (_drag is not { } d) return;
            ReleasePointerCapture(e.Pointer);
            _drag = null;
            _fraction = d;
            Seeked?.Invoke(d);
            Lay();
        };
        PointerCaptureLost += (_, _) => { _drag = null; Lay(); };
    }

    public double Fraction
    {
        get => _drag ?? _fraction;
        set
        {
            _fraction = Math.Clamp(value, 0, 1);
            if (_drag is null) Lay();
        }
    }

    private double At(PointerRoutedEventArgs e) => ActualWidth <= 0 ? 0 : Math.Clamp(e.GetCurrentPoint(this).Position.X / ActualWidth, 0, 1);

    /// <summary>Where the sea changes colour (0 to 1) and that colour; null hides the dot.</summary>
    public void SetMarker(double? fraction, Color color)
    {
        var at = fraction is { } f ? Math.Clamp(f, 0, 1) : (double?)null;
        if (at == _marker && color == _markerColor) return;
        _marker = at;
        _markerColor = color;
        _dot.Background = new SolidColorBrush(color);
        _passed = null;
        Paint();
        Lay();
    }

    private void Paint()
    {
        _track.Background = Ink.Fill(22);
        _dot.BorderBrush = Ink.Fill(90);
        var passed = _marker is { } m && Fraction >= m;
        if (passed == _passed) return;
        _passed = passed;
        if (passed)
        {
            var p = Ink.Primary.Color;
            byte Mix(byte a, byte b) => (byte)Math.Round(a + (b - a) * 0.45);
            _fill.Background = new SolidColorBrush(Color.FromArgb(255, Mix(_markerColor.R, p.R), Mix(_markerColor.G, p.G), Mix(_markerColor.B, p.B)));
        }
        else _fill.Background = new SolidColorBrush(Ink.Fill(85).Color);
    }

    private void Lay()
    {
        var want = _drag is not null ? 10 : _over ? 7 : 5;
        if (Math.Abs(want - _thick) > 0.01 && !_framed)
        {
            _framed = true;
            _stepAt = DateTime.UtcNow;
            Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += OnFrame;
        }
        Thick(_thick);
        _fill.Width = Math.Max(0, ActualWidth * Fraction);
        if (_marker is { } m)
        {
            _dot.Visibility = Visibility.Visible;
            _dot.Margin = new Thickness(Math.Max(0, ActualWidth - 9) * m, 0, 0, 0);
        }
        else _dot.Visibility = Visibility.Collapsed;
        if (_passed != (_marker is { } mm && Fraction >= mm)) Paint();
    }

    private void Thick(double thick)
    {
        var t = Math.Max(1, thick);
        _track.Height = _fill.Height = t;
        _track.CornerRadius = _fill.CornerRadius = new CornerRadius(t / 2);
    }

    private void OnFrame(object? sender, object e)
    {
        var want = _drag is not null ? 10 : _over ? 7 : 5;
        var now = DateTime.UtcNow;
        var dt = Math.Min(0.05, (now - _stepAt).TotalSeconds);
        _stepAt = now;
        var s = Motion.SystemSnappy;
        var w = 2 * Math.PI / s.Response;
        var steps = Math.Max(1, (int)Math.Ceiling(dt * 240));
        for (var i = 0; i < steps; i++)
        {
            var a = -w * w * (_thick - want) - 2 * s.Damping * w * _speed;
            _speed += a * dt / steps;
            _thick += _speed * dt / steps;
        }
        if (Math.Abs(_thick - want) < 0.02 && Math.Abs(_speed) < 0.5)
        {
            _thick = want;
            _speed = 0;
            _framed = false;
            Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= OnFrame;
        }
        Thick(_thick);
    }
}

/// <summary>A spring as SwiftUI states it: <see cref="Response"/> in seconds (the undamped period) and the damping
/// fraction. Composition's <c>Period</c> is 1/ω, so it is the response over 2π.</summary>
public readonly record struct Spring(double Response, double Damping)
{
    public TimeSpan Period => TimeSpan.FromSeconds(Response / (2 * Math.PI));

    /// <summary>The Mac's <c>.compose(ratio, stiffness)</c> (mass 1): ω = √stiffness.</summary>
    public static Spring Compose(double ratio, double stiffness) => new(2 * Math.PI / Math.Sqrt(stiffness), ratio);
}

/// <summary>The Mac's motion (<c>apple/GluSpot/App/Motion.swift</c>) and the springs shared by the pages. Every spring in
/// the app comes from here, so Windows moves as the Mac does.</summary>
public static class Motion
{
    public static readonly Spring Smooth = new(0.5, 1);
    public static readonly Spring Snappy = new(0.4, 0.85);
    public static readonly Spring Bouncy = new(0.5, 0.7);
    public static readonly Spring Sheet = new(0.45, 0.88);
    /// <summary>SwiftUI's <c>.snappy</c> (duration 0.5, bounce 0.15).</summary>
    public static readonly Spring SystemSnappy = new(0.5, 0.85);
    /// <summary>MacLyricsView: the sung line's scroll, and the 翻译 toggle.</summary>
    public static readonly Spring LyricFollow = new(0.55, 0.86);
    public static readonly Spring LyricToggle = new(0.42, 0.9);

    /// <summary>Springs <paramref name="target"/> ("Translation" or "Scale") of <paramref name="e"/> to <paramref name="to"/>.</summary>
    public static void To(UIElement e, string target, Vector3 to, Spring s, TimeSpan delay = default)
    {
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var a = c.CreateSpringVector3Animation();
        a.Target = target;
        a.FinalValue = to;
        a.DampingRatio = (float)s.Damping;
        a.Period = s.Period;
        if (delay > TimeSpan.Zero)
        {
            a.DelayTime = delay;
            a.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
        }
        e.StartAnimation(a);
    }

    /// <summary>Scales <paramref name="e"/> about its centre on a spring.</summary>
    public static void ScaleTo(FrameworkElement e, float scale, Spring s)
    {
        e.CenterPoint = new Vector3((float)e.ActualWidth / 2, (float)e.ActualHeight / 2, 0);
        To(e, "Scale", new Vector3(scale, scale, 1), s);
    }

    /// <summary>An SF Symbol's replace, kept sharp: the new glyph fades in where it stands. A composition scale would
    /// stretch the glyph's bitmap and leave it soft until it settles, so the glyph is never scaled.</summary>
    public static void Replaced(FrameworkElement e)
    {
        e.Scale = Vector3.One;
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var fade = c.CreateScalarKeyFrameAnimation();
        fade.Target = "Opacity";
        fade.InsertKeyFrame(0, 0);
        fade.InsertKeyFrame(1, 1, c.CreateCubicBezierEasingFunction(new Vector2(0.2f, 0.8f), new Vector2(0.3f, 1)));
        fade.Duration = TimeSpan.FromMilliseconds(220);
        e.StartAnimation(fade);
    }

    /// <summary>Fades <paramref name="e"/> out on the compositor (its Opacity property stays as it was).</summary>
    public static void FadeOut(UIElement e, int ms)
    {
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var fade = c.CreateScalarKeyFrameAnimation();
        fade.Target = "Opacity";
        fade.InsertKeyFrame(1, 0, c.CreateCubicBezierEasingFunction(new Vector2(0.4f, 0), new Vector2(1, 1)));
        fade.Duration = TimeSpan.FromMilliseconds(ms);
        e.StartAnimation(fade);
    }

    /// <summary>Fades <paramref name="e"/> up from clear over <paramref name="ms"/>, easing out.</summary>
    public static void FadeIn(UIElement e, int ms)
    {
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var fade = c.CreateScalarKeyFrameAnimation();
        fade.Target = "Opacity";
        fade.InsertKeyFrame(0, 0);
        fade.InsertKeyFrame(1, 1, c.CreateCubicBezierEasingFunction(new Vector2(0.2f, 0.8f), new Vector2(0.3f, 1)));
        fade.Duration = TimeSpan.FromMilliseconds(ms);
        e.StartAnimation(fade);
    }

    /// <summary>What has just loaded rises into place, fading up, one after another from the top (at most eight staggered).</summary>
    public static void Reveal(IEnumerable<UIElement> items, int stagger = 45)
    {
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        var i = 0;
        foreach (var e in items)
        {
            var delay = TimeSpan.FromMilliseconds(Math.Min(i++, 7) * stagger);
            e.Translation = new Vector3(0, 16, 0);
            To(e, "Translation", Vector3.Zero, Spring.Compose(0.9, 340), delay);
            var fade = c.CreateScalarKeyFrameAnimation();
            fade.Target = "Opacity";
            fade.InsertKeyFrame(0, 0);
            fade.InsertKeyFrame(1, 1, c.CreateCubicBezierEasingFunction(new Vector2(0.2f, 0.8f), new Vector2(0.3f, 1)));
            fade.Duration = TimeSpan.FromMilliseconds(280);
            fade.DelayTime = delay;
            fade.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
            e.StartAnimation(fade);
        }
    }

    /// <summary>Slides <paramref name="e"/> in from (<paramref name="dx"/>, <paramref name="dy"/>) on a spring, fading up.</summary>
    public static void Arrive(UIElement e, float dx, float dy, Spring s, int fadeMs = 240)
    {
        var c = Microsoft.UI.Xaml.Media.CompositionTarget.GetCompositorForCurrentThread();
        e.Translation = new Vector3(dx, dy, 0);
        To(e, "Translation", Vector3.Zero, s);
        var fade = c.CreateScalarKeyFrameAnimation();
        fade.Target = "Opacity";
        fade.InsertKeyFrame(0, 0);
        fade.InsertKeyFrame(1, 1);
        fade.Duration = TimeSpan.FromMilliseconds(fadeMs);
        e.StartAnimation(fade);
    }
}
