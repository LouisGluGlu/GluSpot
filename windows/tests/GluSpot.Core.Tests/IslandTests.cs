using GluSpot.Core.Island;
using GluSpot.Core.Settings;
using Xunit;

namespace GluSpot.Core.Tests;

public class IslandPlacementTests
{
    private static readonly Box Screen = new(0, 0, 1920, 1080);

    [Theory]
    [InlineData(false, false, HostEnv.Native)]
    [InlineData(false, true, HostEnv.Native)]
    [InlineData(true, false, HostEnv.DockOnly)]
    [InlineData(true, true, HostEnv.DockFinder)]
    public void Env_comes_from_live_evidence(bool dock, bool bar, HostEnv want) => Assert.Equal(want, PlacementRules.Env(dock, bar));

    [Fact]
    public void Places_per_host()
    {
        Assert.Equal([IslandPlacement.Top, IslandPlacement.Free, IslandPlacement.Finder], PlacementRules.Available(HostEnv.DockOnly));
        Assert.Equal([IslandPlacement.Top, IslandPlacement.Free, IslandPlacement.Finder, IslandPlacement.Tasker], PlacementRules.Available(HostEnv.Native));
        Assert.Equal(IslandPlacement.Finder, PlacementRules.Canonical(IslandPlacement.Finder, HostEnv.Native));
        Assert.Equal(IslandPlacement.Free, PlacementRules.Canonical(IslandPlacement.Tasker, HostEnv.DockFinder));
        Assert.Equal(IslandPlacement.Finder, PlacementRules.Canonical(IslandPlacement.Finder, HostEnv.DockOnly));
    }

    [Fact]
    public void Top_band_middle_is_top_sides_are_finder_below_is_free()
    {
        var bar = new Box(0, 0, 1920, 30);
        Assert.Equal(IslandPlacement.Top, PlacementRules.TopBandZone(Screen, bar, 300, 960, 10, 10, IslandPlacement.Free, 1));
        Assert.Equal(IslandPlacement.Finder, PlacementRules.TopBandZone(Screen, bar, 300, 300, 10, 10, IslandPlacement.Free, 1));
        Assert.Equal(IslandPlacement.Free, PlacementRules.TopBandZone(Screen, bar, 300, 960, 200, 200, IslandPlacement.Top, 1));
        // As on the Mac: the pointer over the top island's place (300 wide) is top; the top island keeps 36 of slack, others 8.
        Assert.Equal(IslandPlacement.Top, PlacementRules.TopBandZone(Screen, bar, 300, 960 + 180, 10, 10, IslandPlacement.Top, 1));
        Assert.Equal(IslandPlacement.Finder, PlacementRules.TopBandZone(Screen, bar, 300, 960 + 190, 10, 10, IslandPlacement.Top, 1));
        Assert.Equal(IslandPlacement.Finder, PlacementRules.TopBandZone(Screen, bar, 300, 960 + 170, 10, 10, IslandPlacement.Finder, 1));
        Assert.Equal(IslandPlacement.Top, PlacementRules.TopBandZone(Screen, bar, 300, 960 + 150, 10, 10, IslandPlacement.Finder, 1));
    }

    [Fact]
    public void Native_zones()
    {
        var bar = new Box(0, 1032, 1920, 1080);
        // Top edge: only the middle is the top island; slid to either side it is the status bar.
        Assert.Equal(IslandPlacement.Top, PlacementRules.NativeZone(Screen, bar, Box.At(810, 10, 300, 36), 960, 300, IslandPlacement.Free, 1));
        Assert.Equal(IslandPlacement.Finder, PlacementRules.NativeZone(Screen, bar, Box.At(100, 10, 300, 36), 250, 300, IslandPlacement.Free, 1));
        Assert.Equal(IslandPlacement.Finder, PlacementRules.NativeZone(Screen, bar, Box.At(1500, 10, 300, 36), 1650, 300, IslandPlacement.Top, 1));
        Assert.Equal(IslandPlacement.Top, PlacementRules.NativeZone(Screen, bar, Box.At(850, 10, 300, 36), 1000, 300, IslandPlacement.Top, 1));
        Assert.Equal(IslandPlacement.Finder, PlacementRules.NativeZone(Screen, bar, Box.At(850, 10, 300, 36), 1200, 300, IslandPlacement.Free, 1));
        Assert.Equal(IslandPlacement.Tasker, PlacementRules.NativeZone(Screen, bar, Box.At(500, 1000, 300, 36), 650, 300, IslandPlacement.Free, 1));
        Assert.Equal(IslandPlacement.Free, PlacementRules.NativeZone(Screen, bar, Box.At(500, 500, 300, 36), 650, 300, IslandPlacement.Free, 1));
    }

    [Fact]
    public void Detach_threshold() => Assert.True(PlacementRules.DetachesFromFinder(23, 1) && !PlacementRules.DetachesFromFinder(17, 1));

    [Theory]
    [InlineData(HostEnv.DockFinder, false, true, IslandPlacement.Finder, false, "")]
    [InlineData(HostEnv.DockFinder, true, true, IslandPlacement.Finder, true, "finder-hidden")]
    [InlineData(HostEnv.DockFinder, true, false, IslandPlacement.Finder, false, "")]
    [InlineData(HostEnv.DockOnly, false, false, IslandPlacement.Top, true, "dock-only")]
    [InlineData(HostEnv.DockOnly, false, true, IslandPlacement.Top, true, "dock-only")]
    [InlineData(HostEnv.Native, false, true, IslandPlacement.Tasker, false, "")]
    [InlineData(HostEnv.Native, true, true, IslandPlacement.Tasker, true, "taskbar-hidden")]
    [InlineData(HostEnv.Native, true, false, IslandPlacement.Tasker, false, "")]
    public void Fullscreen_truth_table(HostEnv env, bool hidden, bool follow, IslandPlacement mode, bool hide, string reason) =>
        Assert.Equal((mode, hide, reason), PlacementRules.Fullscreen(env, hidden, follow));

    [Fact]
    public void Fullscreen_snapshot_restores_once_and_manual_change_drops_it()
    {
        var t = new FullscreenTracker();
        var snap = new PlacementSnapshot(IslandPlacement.Free, 10, 20, 0.5, 0.5);
        Assert.Null(t.Update(true, () => snap));
        Assert.Null(t.Update(true, () => throw new InvalidOperationException()));
        Assert.Equal(snap, t.Update(false, () => snap));
        Assert.Null(t.Update(false, () => snap));
        t.Update(true, () => snap);
        t.ManualChange();
        Assert.Null(t.Update(false, () => snap));
    }

    [Fact]
    public void Taskbar_gaps_avoid_icons_and_pick_the_nearest_fit()
    {
        var bar = new Box(0, 1032, 1920, 1080);
        var spans = TaskbarGaps.Free(bar, [new Box(0, 1032, 50, 1080), new Box(800, 1032, 1120, 1080), new Box(1700, 1032, 1920, 1080)], 6);
        Assert.Equal([(56.0, 794.0), (1126.0, 1694.0)], spans);
        Assert.Equal((1126.0, 1694.0), TaskbarGaps.Pick(spans, 300, 1300));
        Assert.Equal((56.0, 794.0), TaskbarGaps.Pick(spans, 700, 1500));
        Assert.Equal((56.0, 794.0), TaskbarGaps.Pick(spans, 900, 1500));
    }
}

public class IslandMaterialTests
{
    private static byte[] Fill(int n, byte r, byte g, byte b, int noise = 0)
    {
        var a = new byte[n * 3];
        for (var i = 0; i < n; i++)
        {
            var d = noise == 0 ? 0 : (i * 37 % (noise * 2)) - noise;
            a[i * 3] = (byte)Math.Clamp(r + d, 0, 255);
            a[i * 3 + 1] = (byte)Math.Clamp(g + d, 0, 255);
            a[i * 3 + 2] = (byte)Math.Clamp(b + d, 0, 255);
        }
        return a;
    }

    [Fact]
    public void Same_inside_and_outside_is_clear() =>
        Assert.Equal(BarTransparency.Clear, MaterialClassifier.Classify(Fill(40, 90, 120, 200, 20), Fill(40, 92, 121, 199, 20)).Kind);

    [Fact]
    public void Tinted_varied_inside_is_translucent()
    {
        var m = MaterialClassifier.Classify(Fill(40, 70, 100, 170, 20), Fill(40, 90, 120, 200, 20));
        Assert.Equal(BarTransparency.Translucent, m.Kind);
        Assert.InRange(m.Alpha, 0.35, 0.78);
    }

    [Fact]
    public void Flat_dark_bar_is_solid()
    {
        var m = MaterialClassifier.Classify(Fill(40, 32, 32, 32), Fill(40, 200, 180, 160, 20));
        Assert.Equal(BarTransparency.Solid, m.Kind);
        Assert.InRange(m.Alpha, 0.85, 0.95);
    }
}

public class IslandGeometryTests
{
    private static IslandDesk Desk(HostEnv env, double scale = 1) => new()
    {
        Screen = new Box(0, 0, 1920 * scale, 1080 * scale),
        Scale = scale,
        Env = env,
        FinderBar = env == HostEnv.DockFinder ? new Box(0, 0, 1920 * scale, 30 * scale) : null,
        Taskbar = env == HostEnv.Native ? new Box(0, 1032 * scale, 1920 * scale, 1080 * scale) : null,
    };

    [Fact]
    public void Top_hangs_centred_with_square_top()
    {
        var m = IslandMeasure.Default;
        var r = IslandGeometry.Compact(IslandPlacement.Top, Desk(HostEnv.DockFinder), m, new IslandSettings());
        Assert.Equal(0, r.Top);
        Assert.Equal(960, r.CenterX, 1e-6);
        Assert.Equal(64.5 + 258, r.Width, 1e-6);
        Assert.Equal(0, IslandGeometry.Corners(IslandPlacement.Top, false, 30).Top);
    }

    [Fact]
    public void Free_scales_with_the_monitor_and_stays_on_screen()
    {
        var r = IslandGeometry.Compact(IslandPlacement.Free, Desk(HostEnv.Native, 1.5), IslandMeasure.Default, new IslandSettings { FreeX = 99999, FreeY = -50 });
        Assert.Equal(36 * 1.5, r.Height, 1e-6);
        Assert.True(r.Right <= 1920 * 1.5 && r.Top >= 0);
    }

    [Fact]
    public void Finder_island_sits_in_the_bar_by_thirds()
    {
        var d = Desk(HostEnv.DockFinder);
        var left = IslandGeometry.Compact(IslandPlacement.Finder, d, IslandMeasure.Default, new IslandSettings { FinderRatio = 0.1 });
        Assert.Equal(192, left.Left, 1e-6);
        Assert.Equal(30, left.Height, 1e-6);
        Assert.Equal(0.1, IslandGeometry.KeepRatio(d.FinderBar!.Value, left), 6);
        var right = IslandGeometry.Compact(IslandPlacement.Finder, d, IslandMeasure.Default, new IslandSettings { FinderRatio = 0.9 });
        Assert.Equal(1728, right.Right, 1e-6);
    }

    [Fact]
    public void Tasker_stays_out_of_occupied_spans_and_opens_upward()
    {
        var d = Desk(HostEnv.Native) with { TaskbarOccupied = [new Box(700, 1032, 1220, 1080)] };
        var c = IslandGeometry.Compact(IslandPlacement.Tasker, d, IslandMeasure.Default, new IslandSettings());
        Assert.False(c.Overlaps(new Box(700, 1032, 1220, 1080)));
        var o = IslandGeometry.Open(IslandPlacement.Tasker, c, d, IslandMeasure.Default);
        Assert.True(o.Bottom <= 1032);
    }

    [Fact]
    public void Measure_takes_the_sixtieth_percentile_within_bounds()
    {
        Assert.Equal(258, IslandMeasure.Of(null, Lyrics.LyricSheet.Empty, false).LyricWidth);
        Assert.Equal(14 * 3, IslandMeasure.TextWidth("你好吗", 14), 1e-6);
    }
}
