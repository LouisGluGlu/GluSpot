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
    /// <summary>配色: "follow" (the playing cover) or "custom".</summary>
    public const string AccentMode = "accentMode";
    /// <summary>The custom accent as 0xRRGGBB.</summary>
    public const string AccentColor = "accentColor";
    /// <summary>GluSpot 听歌时长's unit: "hours" or "minutes".</summary>
    public const string ListenUnit = "listenUnit";
    /// <summary>Recent searches, newest first, one per line.</summary>
    public const string SearchHistory = "searchHistory";
    /// <summary>歌单's cover size: 2 (大), 3 (中) or 4 (小) columns' worth.</summary>
    public const string ListCols = "pl.cols";
    public const string ListCover = "pl.cover";
    public const string Quality = "quality";
    /// <summary>网易云漫游's style (RoamMode.Id), 私人 DJ on or off, and its voice.</summary>
    public const string RoamMode = "roam.netease";
    public const string Dj = "dj";
    public const string DjVoice = "djVoice";
    /// <summary>补全音源: a matching Bilibili upload when no platform plays a song.</summary>
    public const string BiliFallback = "biliFallback";
    /// <summary>跟随其他播放器: 网易云音乐 / QQ 音乐 desktop playing are followed (on unless turned off).</summary>
    public const string FollowExternal = "followExternal";
    public const string UiStyle = "ui.style";
    public const string CacheMB = "cacheMB";
    public const string HomeCols = "home.cols";
    public const string UndoMotion = "undo.motion";
    /// <summary>多设备合唱's AirPlay sender identity (MAC-like), made once per installation.</summary>
    public const string AirPlaySourceId = "airplay.sourceId";
    /// <summary>多设备合唱's 同步微调 per Windows output: <c>endpoint=ms</c> lines.</summary>
    public const string AirPlayOffsets = "airplay.offsets";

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
    /// <summary>The free island's top-left corner, physical pixels.</summary>
    public const string IslandFreeX = "island.freeX";
    public const string IslandFreeY = "island.freeY";
    /// <summary>Where along the taskbar the taskbar island sits, 0…1 (thirds rule).</summary>
    public const string IslandTaskbarCenter = "island.taskbarCenter";
    /// <summary>Plain Windows: where along the top edge the top island was dropped, 0…1.</summary>
    public const string IslandTopCenter = "island.topCenter";
    /// <summary>The bar beside the island lets the desktop through (透明栏). Unset follows the detection;
    /// once the user sets it, detection only suggests (decision 5, like Mac's 模拟刘海).</summary>
    public const string IslandClearBar = "island.clearBar";

    /// <summary>Set once 6.52's settings have been read in; holds the file they came from.</summary>
    public const string ImportedFrom652 = "imported.v652";
}
