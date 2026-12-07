using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace GluSpot.App;

/// <summary>The app's icons: Ionicons drawn as shapes, in place of Segoe's system glyphs, so they read like the
/// Mac's and Android's (filled where the Mac uses a .fill symbol).</summary>
public static partial class Icons
{
    public static IconView Make(string name, double size, Brush? ink = null) => new(name, size, ink ?? Ink.Primary);

    internal static (string Data, double Stroke)[] Parts(string name) => Shapes.TryGetValue(name, out var p) ? p : [];
}

/// <summary>One icon, <see cref="Size"/> square, in <see cref="Ink"/>; <see cref="Symbol"/> may change.</summary>
public sealed partial class IconView : Grid
{
    private readonly Canvas _canvas = new() { Width = 512, Height = 512 };
    private Brush _ink;
    private string _name = "";

    public IconView(string name, double size, Brush ink)
    {
        _ink = ink;
        IsHitTestVisible = false;
        VerticalAlignment = VerticalAlignment.Center;
        HorizontalAlignment = HorizontalAlignment.Center;
        Children.Add(new Viewbox { Child = _canvas, Stretch = Stretch.Uniform });
        Size = size;
        Symbol = name;
    }

    public double Size
    {
        get => Width;
        set { Width = value; Height = value; }
    }

    public string Symbol
    {
        get => _name;
        set
        {
            if (value == _name) return;
            _name = value;
            _canvas.Children.Clear();
            foreach (var (data, stroke) in Icons.Parts(value))
            {
                var p = new Microsoft.UI.Xaml.Shapes.Path { Data = (Geometry)XamlBindingHelper.ConvertValue(typeof(Geometry), data) };
                if (stroke > 0)
                {
                    p.StrokeThickness = stroke;
                    p.StrokeStartLineCap = p.StrokeEndLineCap = PenLineCap.Round;
                    p.StrokeLineJoin = PenLineJoin.Round;
                }
                _canvas.Children.Add(p);
            }
            Paint();
        }
    }

    public Brush Ink
    {
        get => _ink;
        set { _ink = value; Paint(); }
    }

    private void Paint()
    {
        foreach (var c in _canvas.Children)
            if (c is Microsoft.UI.Xaml.Shapes.Path p)
            {
                if (p.StrokeThickness > 0 && p.StrokeLineJoin == PenLineJoin.Round) p.Stroke = _ink;
                else p.Fill = _ink;
            }
    }
}
