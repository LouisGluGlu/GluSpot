using System.Text.Json.Nodes;
using GluSpot.Core.Settings;

namespace GluSpot.Core.Tests;

public class SettingsStoreTests
{
    [Fact]
    public void Missing_file_gives_defaults()
    {
        using var dir = new TempDir();
        var s = SettingsStore.Load(dir.File("settings.json"));
        Assert.Equal(ThemeMode.System, s.Theme);
        Assert.Equal(BackgroundStyle.SeaLevel, s.Background);
        Assert.Equal(IslandPlacement.Top, s.IslandPlacement);
        Assert.Equal(IslandAppearance.Glass, s.IslandAppearance);
        Assert.Equal(FinderBarStyle.Transparent, s.FinderBarStyle);
        Assert.Equal(0.5, s.FinderBarCenter);
        Assert.True(s.HideWithBar);
        Assert.True(s.WatchMyDockFinder);
        Assert.True(s.ShowTranslation);
        Assert.True(s.IslandEnabled);
        Assert.Equal("#16BCFF", s.IslandFallbackColor);
        Assert.False(File.Exists(s.Path));
    }

    [Fact]
    public void Values_round_trip_through_disk()
    {
        using var dir = new TempDir();
        var path = dir.File("nested", "settings.json");
        var s = SettingsStore.Load(path);
        s.Theme = ThemeMode.Dark;
        s.Background = BackgroundStyle.Dynamic;
        s.IslandPlacement = IslandPlacement.Finder;
        s.IslandAppearance = IslandAppearance.Solid;
        s.FinderBarStyle = FinderBarStyle.Capsule;
        s.FinderBarCenter = 0.25;
        s.HideWithBar = false;
        s.IslandFallbackColor = "#abcdef";
        s.Save();

        var again = SettingsStore.Load(path);
        Assert.Equal(ThemeMode.Dark, again.Theme);
        Assert.Equal(BackgroundStyle.Dynamic, again.Background);
        Assert.Equal(IslandPlacement.Finder, again.IslandPlacement);
        Assert.Equal(IslandAppearance.Solid, again.IslandAppearance);
        Assert.Equal(FinderBarStyle.Capsule, again.FinderBarStyle);
        Assert.Equal(0.25, again.FinderBarCenter);
        Assert.False(again.HideWithBar);
        Assert.Equal("#ABCDEF", again.IslandFallbackColor);
        Assert.False(File.Exists(path + ".tmp"));
    }

    [Fact]
    public void Unknown_keys_survive_a_save()
    {
        using var dir = new TempDir();
        var path = dir.File("settings.json");
        File.WriteAllText(path, """{"future.key": {"a": 1}, "theme": "light"}""");
        var s = SettingsStore.Load(path);
        s.Theme = ThemeMode.Dark;
        s.Save();
        var json = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
        Assert.Equal(1, (int)json["future.key"]!["a"]!);
        Assert.Equal("dark", (string)json["theme"]!);
    }

    [Fact]
    public void Wrong_types_read_as_defaults()
    {
        using var dir = new TempDir();
        var path = dir.File("settings.json");
        File.WriteAllText(path, """{"island.solid": "yes", "island.finderBarCenter": "x", "island.place": 3, "island.fallbackColor": "blue"}""");
        var s = SettingsStore.Load(path);
        Assert.Equal(IslandAppearance.Glass, s.IslandAppearance);
        Assert.Equal(0.5, s.FinderBarCenter);
        Assert.Equal(IslandPlacement.Top, s.IslandPlacement);
        Assert.Equal("#16BCFF", s.IslandFallbackColor);
    }

    [Fact]
    public void Unreadable_file_is_moved_aside_not_overwritten()
    {
        using var dir = new TempDir();
        var path = dir.File("settings.json");
        File.WriteAllText(path, "{ not json");
        var s = SettingsStore.Load(path);
        Assert.NotNull(s.RecoveredFrom);
        Assert.Equal("{ not json", File.ReadAllText(s.RecoveredFrom!));
        Assert.False(File.Exists(path));
        Assert.Equal(ThemeMode.System, s.Theme);
    }

    [Fact]
    public void Own_folder_keeps_652_file_untouched() =>
        Assert.Equal(Path.Combine("A", "GluSpot", "v6", "settings.json"), SettingsLocation.SettingsFile("A"));
}
