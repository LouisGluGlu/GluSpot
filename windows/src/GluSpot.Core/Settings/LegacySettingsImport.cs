using System.Text.Json;
using System.Text.Json.Nodes;

namespace GluSpot.Core.Settings;

/// <summary>Reads a 6.52 <c>settings.json</c> (the Python app's <c>v2_*</c> keys) into the new store,
/// once. The old file is only read, never changed, so 6.52 keeps working beside the new app.</summary>
public static class LegacySettingsImport
{
    public enum Result { Imported, AlreadyImported, NoLegacyFile, Unreadable }

    /// <summary>Where 6.52 keeps its settings. A source run and the installed app both use
    /// <c>%APPDATA%\GluSpot</c> unless 6.52 was installed as a packaged copy, which keeps a
    /// <c>GluSpot</c> folder next to its program directory (<c>local/branding.py</c>).</summary>
    public static IReadOnlyList<string> CandidateFiles(string appDataDirectory, string? legacyProgramDirectory = null)
    {
        var files = new List<string>();
        if (!string.IsNullOrWhiteSpace(legacyProgramDirectory))
        {
            files.Add(Path.Combine(legacyProgramDirectory, "GluSpot", "settings.json"));
        }
        files.Add(Path.Combine(appDataDirectory, "GluSpot", "settings.json"));
        return files;
    }

    public static Result ImportFirstFound(SettingsStore target, IEnumerable<string> candidates)
    {
        if (target.Contains(SettingKeys.ImportedFrom652))
        {
            return Result.AlreadyImported;
        }
        foreach (var file in candidates)
        {
            if (!File.Exists(file))
            {
                continue;
            }
            JsonObject? legacy;
            try
            {
                legacy = JsonNode.Parse(File.ReadAllText(file)) as JsonObject;
            }
            catch (Exception e) when (e is JsonException or IOException or UnauthorizedAccessException)
            {
                return Result.Unreadable;
            }
            if (legacy is null)
            {
                return Result.Unreadable;
            }
            Apply(target, legacy);
            target.SetString(SettingKeys.ImportedFrom652, file);
            return Result.Imported;
        }
        return Result.NoLegacyFile;
    }

    /// <summary>Copies the settings that have a counterpart in 6.53. Anything else in the old file
    /// (capture profiles, retired lyric effects, plug-in keys) is left behind.</summary>
    internal static void Apply(SettingsStore target, JsonObject legacy)
    {
        if (Text(legacy, "v2_theme_mode") is { } theme)
        {
            target.Theme = SettingValues.ParseTheme(theme);
        }
        // 6.52's 跟随系统 island style (white or black by the Windows theme) has no counterpart on
        // the other platforms; it keeps the 6.53 default instead of guessing one.
        switch (Text(legacy, "v2_music_ambience_style")?.Trim().ToLowerInvariant())
        {
            case "sea_level" or "duotone_full":
                target.Background = BackgroundStyle.SeaLevel;
                break;
            case "solid_album":
                target.Background = BackgroundStyle.SolidAlbum;
                break;
        }
        if (Text(legacy, "v2_location_mode") is { } place)
        {
            target.IslandPlacement = SettingValues.ParsePlacement(place);
        }
        if (Text(legacy, "v2_island_appearance") is { } appearance)
        {
            target.IslandAppearance = appearance.Trim().Equals("solid", StringComparison.OrdinalIgnoreCase)
                ? IslandAppearance.Solid
                : IslandAppearance.Glass;
        }
        if (Text(legacy, "v2_finder_bar_style") is { } face)
        {
            target.FinderBarStyle = SettingValues.ParseFinderBarStyle(face);
        }
        if (legacy["v2_finder_bar_center_ratio"] is JsonValue ratio && ratio.TryGetValue(out double center))
        {
            target.FinderBarCenter = center;
        }
        if (Flag(legacy, "v2_bar_hide_follow_enabled") is { } hide)
        {
            target.HideWithBar = hide;
        }
        if (Flag(legacy, "v2_mydockfinder_monitor_enabled") is { } watch)
        {
            target.WatchMyDockFinder = watch;
        }
        if (SettingValues.NormalizeHexColor(Text(legacy, "v2_solid_album_background_fallback")) is { } fallback)
        {
            target.IslandFallbackColor = fallback;
        }
    }

    private static string? Text(JsonObject o, string key) =>
        o[key] is JsonValue v && v.TryGetValue(out string? s) ? s : null;

    private static bool? Flag(JsonObject o, string key) =>
        o[key] is JsonValue v && v.TryGetValue(out bool b) ? b : null;
}
