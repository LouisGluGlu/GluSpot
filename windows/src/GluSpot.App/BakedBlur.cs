using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Text;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using global::Windows.UI;

namespace GluSpot.App;

/// <summary>A text that can be shown blurred (MacLyricsView's BakedBlur): the blur is drawn once into a bitmap with
/// room for its spread instead of a live effect recomposited every frame. The text stays laid out underneath, so
/// the row keeps its size; while blurred only the bitmap shows.</summary>
public sealed partial class BlurText : Grid
{
    private readonly Image _baked = new()
    {
        IsHitTestVisible = false,
        Stretch = Stretch.None,
        HorizontalAlignment = HorizontalAlignment.Left,
        VerticalAlignment = VerticalAlignment.Top,
        Visibility = Visibility.Collapsed,
    };
    private double _radius;
    private string _key = "";

    public TextBlock Text { get; }

    /// <summary>The blur's spread hangs outside the text instead of adding to its size, so blurring moves nothing
    /// around it (an aside rests blurred: as it was, its row grew and the read aside dropped as it was handed over).</summary>
    public bool KeepSize { get; init; }

    public BlurText(TextBlock text)
    {
        Text = text;
        Children.Add(text);
        Children.Add(_baked);
        SizeChanged += (_, _) => Bake();
    }

    /// <summary>The blur radius in DIPs; 0 shows the plain text.</summary>
    public double Radius
    {
        get => _radius;
        set
        {
            var r = Math.Round(value * 4) / 4;
            if (r == _radius) return;
            _radius = r;
            Bake();
        }
    }

    private void Bake()
    {
        if (_radius <= 0 || string.IsNullOrEmpty(Text.Text))
        {
            Text.Opacity = 1;
            _baked.Visibility = Visibility.Collapsed;
            return;
        }
        var w = Text.ActualWidth;
        var h = Text.ActualHeight;
        if (w <= 0 || h <= 0 || XamlRoot is null) return;
        var color = Text.Foreground is SolidColorBrush b ? b.Color : Colors.White;
        var scale = XamlRoot.RasterizationScale;
        var key = $"{_radius}|{w:F1}|{h:F1}|{scale}|{Text.FontSize}|{Text.FontWeight.Weight}|{color}|{Text.Text}";
        if (key != _key)
        {
            try
            {
                var room = Math.Ceiling(_radius * 3);
                // Win2D measures a little wider than XAML: laid out at the XAML width the last word wrapped onto a line
                // below the bitmap and vanished, so the layout (and the bitmap) get some slack.
                var slack = Math.Ceiling(w * 0.06) + 6;
                var device = CanvasDevice.GetSharedDevice();
                var image = new CanvasImageSource(device, (float)(w + slack + 2 * room), (float)(h + 2 * room), (float)(96 * scale));
                var family = Text.FontFamily?.Source is { Length: > 0 } f && f != "XamlAutoFontFamily" && !f.Contains('#') ? f : "Segoe UI";
                using var format = new CanvasTextFormat
                {
                    FontSize = (float)Text.FontSize,
                    FontWeight = Text.FontWeight,
                    WordWrapping = Text.TextWrapping == TextWrapping.NoWrap ? CanvasWordWrapping.NoWrap : CanvasWordWrapping.WholeWord,
                };
                Fonts.Apply(format, family);
                using var layout = new CanvasTextLayout(device, Text.Text, format, (float)(w + slack), (float)h);
                using var text = new CanvasCommandList(device);
                using (var d = text.CreateDrawingSession()) d.DrawTextLayout(layout, (float)room, (float)room, color);
                using var blur = new GaussianBlurEffect { Source = text, BlurAmount = (float)_radius, BorderMode = EffectBorderMode.Soft };
                using (var ds = image.CreateDrawingSession(Colors.Transparent)) ds.DrawImage(blur);
                _baked.Source = image;
                _baked.Margin = KeepSize ? new Thickness(-room, -room, -(room + slack), -room) : new Thickness(-room, -room, 0, 0);
                _key = key;
            }
            catch (Exception e)
            {
                // No blur is better than no line.
                CrashLog.Write("lyric-blur", e);
                Text.Opacity = 1;
                _baked.Visibility = Visibility.Collapsed;
                return;
            }
        }
        Text.Opacity = 0;
        _baked.Visibility = Visibility.Visible;
    }
}
