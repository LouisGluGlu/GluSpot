namespace GluSpot.Core.Settings;

/// <summary>Stored key names. Keys shared with the Apple app use its names (<c>AppModel</c>,
/// <c>@AppStorage</c>) so the platforms read the same; Windows-only island keys sit under
/// <c>island.</c>.</summary>
public static class SettingKeys
{
    public const string Theme = "theme";
    public const string BackgroundStyle = "backgroundStyle";
    public const string Translation = "translation";
    public const string SolidMix = "solidMix";
    public const string SeaMix = "seaMix";
    public const string BarLyrics = "barLyrics";
    public const string CacheMB = "cacheMB";
    public const string HomeCols = "home.cols";
    public const string UndoMotion = "undo.motion";

    /// <summary>Whether the island is shown at all (<c>island</c> on the Apple app).</summary>
    public const string Island = "island";
    /// <summary>外观 纯色 (<c>mac.island.solid</c> on the Mac).</summary>
    public const string IslandSolid = "island.solid";
    public const string IslandPlace = "island.place";
    public const string IslandFinderBarStyle = "island.finderBarStyle";
    public const string IslandFinderBarCenter = "island.finderBarCenter";
    public const string IslandHideWithBar = "island.hideWithBar";
    public const string IslandWatchMyDockFinder = "island.watchMyDockFinder";
    /// <summary>The colour a 纯色 island uses when the song has no cover (6.52's 纯色背景 fallback).</summary>
    public const string IslandFallbackColor = "island.fallbackColor";

    /// <summary>Set once 6.52's settings have been read in; holds the file they came from.</summary>
    public const string ImportedFrom652 = "imported.v652";
}
