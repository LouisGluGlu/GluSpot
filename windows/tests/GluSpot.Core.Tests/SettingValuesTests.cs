using GluSpot.Core.Settings;

namespace GluSpot.Core.Tests;

public class SettingValuesTests
{
    [Theory]
    [InlineData("top", IslandPlacement.Top)]
    [InlineData("free", IslandPlacement.Free)]
    [InlineData("off", IslandPlacement.Free)]
    [InlineData("preview", IslandPlacement.Free)]
    [InlineData("finder", IslandPlacement.Finder)]
    [InlineData("tasker", IslandPlacement.Tasker)]
    [InlineData("taskbar", IslandPlacement.Tasker)]
    [InlineData("compact", IslandPlacement.Tasker)]
    [InlineData("expanded", IslandPlacement.Tasker)]
    [InlineData(" STICK ", IslandPlacement.Stick)]
    [InlineData("nonsense", IslandPlacement.Top)]
    [InlineData(null, IslandPlacement.Top)]
    public void Placement_follows_652_normalisation(string? text, IslandPlacement expected) =>
        Assert.Equal(expected, SettingValues.ParsePlacement(text));

    [Theory]
    [InlineData("capsule", FinderBarStyle.Capsule)]
    [InlineData("fade", FinderBarStyle.Capsule)]
    [InlineData("transparent", FinderBarStyle.Transparent)]
    [InlineData("other", FinderBarStyle.Transparent)]
    public void Finder_bar_style_keeps_retired_fade_as_capsule(string text, FinderBarStyle expected) =>
        Assert.Equal(expected, SettingValues.ParseFinderBarStyle(text));

    [Theory]
    [InlineData("#16bcff", "#16BCFF")]
    [InlineData("16BCFF", "#16BCFF")]
    [InlineData("#16BCF", null)]
    [InlineData("red", null)]
    [InlineData(null, null)]
    public void Hex_colours_are_validated(string? text, string? expected) =>
        Assert.Equal(expected, SettingValues.NormalizeHexColor(text));

    [Fact]
    public void Tokens_round_trip()
    {
        foreach (var b in Enum.GetValues<BackgroundStyle>()) Assert.Equal(b, SettingValues.ParseBackground(SettingValues.Token(b)));
        foreach (var t in Enum.GetValues<ThemeMode>()) Assert.Equal(t, SettingValues.ParseTheme(SettingValues.Token(t)));
        foreach (var p in Enum.GetValues<IslandPlacement>()) Assert.Equal(p, SettingValues.ParsePlacement(SettingValues.Token(p)));
        foreach (var f in Enum.GetValues<FinderBarStyle>()) Assert.Equal(f, SettingValues.ParseFinderBarStyle(SettingValues.Token(f)));
    }

    [Fact]
    public void Background_tokens_match_the_apple_app() // AppModel.Background raw values
    {
        Assert.Equal("sea_level", SettingValues.Token(BackgroundStyle.SeaLevel));
        Assert.Equal("solid_album", SettingValues.Token(BackgroundStyle.SolidAlbum));
        Assert.Equal("dynamic", SettingValues.Token(BackgroundStyle.Dynamic));
    }

    [Fact]
    public void Ratio_is_clamped_and_finite()
    {
        Assert.Equal(1.0, SettingValues.ClampRatio(3));
        Assert.Equal(0.0, SettingValues.ClampRatio(-1));
        Assert.Equal(0.5, SettingValues.ClampRatio(double.NaN));
    }
}
