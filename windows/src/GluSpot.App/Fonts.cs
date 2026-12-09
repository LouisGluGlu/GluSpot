using Microsoft.Graphics.Canvas.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace GluSpot.App;

/// <summary>The app's typeface: MiSans (Xiaomi, free to use in apps, credited in 我的), one variable font for every weight,
/// beside the exe. Without the file (a build that didn't fetch it) the system's fonts stay.</summary>
public static class Fonts
{
    public const string Family = "MiSans VF";
    public static string File => Path.Combine(AppContext.BaseDirectory, "Assets", "Fonts", "MiSansVF.ttf");
    public static bool Have { get; private set; }

    /// <summary>For XAML text.</summary>
    public static FontFamily? Ui { get; private set; }

    public static void Start(ResourceDictionary resources)
    {
        if (!System.IO.File.Exists(File)) return;
        Have = true;
        Ui = new FontFamily($"ms-appx:///Assets/Fonts/MiSansVF.ttf#{Family}");
        resources["ContentControlThemeFontFamily"] = Ui;
        resources[typeof(TextBlock)] = new Style(typeof(TextBlock)) { Setters = { new Setter(TextBlock.FontFamilyProperty, Ui) } };
        resources[typeof(RichTextBlock)] = new Style(typeof(RichTextBlock)) { Setters = { new Setter(RichTextBlock.FontFamilyProperty, Ui) } };
    }

    /// <summary>Win2D text in the app's typeface (else <paramref name="fallback"/>): Win2D takes the file in the family
    /// name, "file#family".</summary>
    public static void Apply(CanvasTextFormat format, string fallback = "Segoe UI") =>
        format.FontFamily = Have ? new Uri(File).AbsoluteUri + "#" + Family : fallback;
}
