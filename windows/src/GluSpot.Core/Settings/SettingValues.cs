using System.Globalization;
using System.Text.RegularExpressions;

namespace GluSpot.Core.Settings;

/// <summary>Background of the library, player page and island. Stored with the desktop names the
/// Apple app also uses (<c>AppModel.Background</c>): sea_level = 纯色 with 随副歌变色, solid_album = 纯色,
/// dynamic = 灵动.</summary>
public enum BackgroundStyle { SeaLevel, SolidAlbum, Dynamic }

/// <summary>Light / dark interface (<c>ThemeMode</c> in the Apple app).</summary>
public enum ThemeMode { System, Light, Dark }

/// <summary>Where the island sits. Top, Free and the two immersive bars (Finder Bar, Tasker Bar)
/// are the Windows placements; Stick is the 6.52 bottom-edge route, kept so old files still read.</summary>
public enum IslandPlacement { Top, Free, Finder, Tasker, Stick }

/// <summary>外观: 玻璃 (default) or 纯色.</summary>
public enum IslandAppearance { Glass, Solid }

/// <summary>Face of the island inside an immersive bar.</summary>
public enum FinderBarStyle { Transparent, Capsule }

/// <summary>Parsing and normalisation of stored values. Unknown or malformed values fall back to
/// the default instead of throwing, so an old or hand-edited file never stops the app.</summary>
public static partial class SettingValues
{
    public static string Token(BackgroundStyle value) => value switch
    {
        BackgroundStyle.SolidAlbum => "solid_album",
        BackgroundStyle.Dynamic => "dynamic",
        _ => "sea_level",
    };

    public static BackgroundStyle ParseBackground(string? text) => Normal(text) switch
    {
        "solid_album" => BackgroundStyle.SolidAlbum,
        "dynamic" => BackgroundStyle.Dynamic,
        _ => BackgroundStyle.SeaLevel,
    };

    public static string Token(ThemeMode value) => value switch
    {
        ThemeMode.Light => "light",
        ThemeMode.Dark => "dark",
        _ => "system",
    };

    /// <summary>6.52's "schedule" (自定时间) has no counterpart on the other platforms; it reads as system.</summary>
    public static ThemeMode ParseTheme(string? text) => Normal(text) switch
    {
        "light" => ThemeMode.Light,
        "dark" => ThemeMode.Dark,
        _ => ThemeMode.System,
    };

    public static string Token(IslandPlacement value) => value switch
    {
        IslandPlacement.Free => "free",
        IslandPlacement.Finder => "finder",
        IslandPlacement.Tasker => "tasker",
        IslandPlacement.Stick => "stick",
        _ => "top",
    };

    /// <summary>Same mapping as 6.52 <c>normalize_location_mode</c>: legacy taskbar names are tasker,
    /// off / preview are free, anything unknown is the default top island.</summary>
    public static IslandPlacement ParsePlacement(string? text) => Normal(text) switch
    {
        "free" or "off" or "preview" => IslandPlacement.Free,
        "finder" => IslandPlacement.Finder,
        "tasker" or "taskbar" or "compact" or "expanded" => IslandPlacement.Tasker,
        "stick" => IslandPlacement.Stick,
        _ => IslandPlacement.Top,
    };

    public static string Token(FinderBarStyle value) => value == FinderBarStyle.Capsule ? "capsule" : "transparent";

    /// <summary>The retired gradient face ("fade") keeps its colour intent as capsule, as in 6.52.</summary>
    public static FinderBarStyle ParseFinderBarStyle(string? text) => Normal(text) switch
    {
        "capsule" or "fade" => FinderBarStyle.Capsule,
        _ => FinderBarStyle.Transparent,
    };

    public static double ClampRatio(double value, double fallback = 0.5) =>
        double.IsFinite(value) ? Math.Clamp(value, 0.0, 1.0) : fallback;

    /// <summary>A colour as #RRGGBB in upper case, or null when the text is not one.</summary>
    public static string? NormalizeHexColor(string? text)
    {
        var value = (text ?? "").Trim();
        if (!HexColor().IsMatch(value))
        {
            return null;
        }
        return "#" + value.TrimStart('#').ToUpper(CultureInfo.InvariantCulture);
    }

    private static string Normal(string? text) => (text ?? "").Trim().ToLowerInvariant();

    [GeneratedRegex("^#?[0-9A-Fa-f]{6}$")]
    private static partial Regex HexColor();
}
