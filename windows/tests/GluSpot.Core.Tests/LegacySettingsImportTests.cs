using GluSpot.Core.Settings;

namespace GluSpot.Core.Tests;

public class LegacySettingsImportTests
{
    private const string Legacy652 = """
    {
      "v2_theme_mode": "schedule",
      "v2_music_ambience_style": "solid_album",
      "v2_location_mode": "taskbar",
      "v2_island_appearance": "SOLID",
      "v2_finder_bar_style": "fade",
      "v2_finder_bar_center_ratio": 0.7,
      "v2_bar_hide_follow_enabled": false,
      "v2_mydockfinder_monitor_enabled": false,
      "v2_solid_album_background_fallback": "#ff8800",
      "v2_capture_app_profiles": {"x": 1}
    }
    """;

    [Fact]
    public void Maps_652_keys_to_653()
    {
        using var dir = new TempDir();
        var legacy = dir.File("GluSpot", "settings.json");
        Directory.CreateDirectory(Path.GetDirectoryName(legacy)!);
        File.WriteAllText(legacy, Legacy652);
        var target = SettingsStore.Load(dir.File("new.json"));

        var result = LegacySettingsImport.ImportFirstFound(target, LegacySettingsImport.CandidateFiles(dir.Path));

        Assert.Equal(LegacySettingsImport.Result.Imported, result);
        Assert.Equal(ThemeMode.System, target.Theme);
        Assert.Equal(BackgroundStyle.SolidAlbum, target.Background);
        Assert.Equal(IslandPlacement.Tasker, target.IslandPlacement);
        Assert.Equal(IslandAppearance.Solid, target.IslandAppearance);
        Assert.Equal(FinderBarStyle.Capsule, target.FinderBarStyle);
        Assert.Equal(0.7, target.FinderBarCenter);
        Assert.False(target.HideWithBar);
        Assert.False(target.WatchMyDockFinder);
        Assert.Equal("#FF8800", target.IslandFallbackColor);
        Assert.Equal(legacy, target.GetString(SettingKeys.ImportedFrom652));
        Assert.Equal(Legacy652, File.ReadAllText(legacy));
    }

    [Fact]
    public void Imports_only_once()
    {
        using var dir = new TempDir();
        var legacy = dir.File("GluSpot", "settings.json");
        Directory.CreateDirectory(Path.GetDirectoryName(legacy)!);
        File.WriteAllText(legacy, Legacy652);
        var target = SettingsStore.Load(dir.File("new.json"));
        LegacySettingsImport.ImportFirstFound(target, [legacy]);
        target.IslandPlacement = IslandPlacement.Free;

        var second = LegacySettingsImport.ImportFirstFound(target, [legacy]);

        Assert.Equal(LegacySettingsImport.Result.AlreadyImported, second);
        Assert.Equal(IslandPlacement.Free, target.IslandPlacement);
    }

    [Fact]
    public void Packaged_copy_is_checked_before_appdata()
    {
        var files = LegacySettingsImport.CandidateFiles("AppData", "Program");
        Assert.Equal(Path.Combine("Program", "GluSpot", "settings.json"), files[0]);
        Assert.Equal(Path.Combine("AppData", "GluSpot", "settings.json"), files[1]);
    }

    [Fact]
    public void System_island_style_keeps_the_653_default()
    {
        using var dir = new TempDir();
        var legacy = dir.File("s.json");
        File.WriteAllText(legacy, """{"v2_music_ambience_style": "system"}""");
        var target = SettingsStore.Load(dir.File("new.json"));
        LegacySettingsImport.ImportFirstFound(target, [legacy]);
        Assert.Equal(BackgroundStyle.SeaLevel, target.Background);
        Assert.False(target.Contains(SettingKeys.BackgroundStyle));
    }

    [Fact]
    public void No_file_and_bad_file_are_reported()
    {
        using var dir = new TempDir();
        var target = SettingsStore.Load(dir.File("new.json"));
        Assert.Equal(LegacySettingsImport.Result.NoLegacyFile, LegacySettingsImport.ImportFirstFound(target, [dir.File("none.json")]));
        var bad = dir.File("bad.json");
        File.WriteAllText(bad, "[1,2]");
        Assert.Equal(LegacySettingsImport.Result.Unreadable, LegacySettingsImport.ImportFirstFound(target, [bad]));
        Assert.False(target.Contains(SettingKeys.ImportedFrom652));
    }
}
