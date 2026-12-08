using GluSpot.Core.Settings;

namespace GluSpot.Core.Island;

/// <summary>The desktop host, from live evidence only (island spec § 2): E1 MyDockFinder with its Finder bar,
/// E2 MyDockFinder without it, E3 plain Windows.</summary>
public enum HostEnv { DockFinder, DockOnly, Native }

/// <summary>A rectangle in screen pixels (left, top, right, bottom).</summary>
public readonly record struct Box(double Left, double Top, double Right, double Bottom)
{
    public double Width => Right - Left;
    public double Height => Bottom - Top;
    public double CenterX => (Left + Right) / 2;
    public double CenterY => (Top + Bottom) / 2;
    public static Box At(double x, double y, double w, double h) => new(x, y, x + w, y + h);
    public Box Inflate(double d) => new(Left - d, Top - d, Right + d, Bottom + d);
    public bool Contains(double x, double y) => x >= Left && x < Right && y >= Top && y < Bottom;
    public bool Overlaps(Box o) => o.Left < Right && o.Right > Left && o.Top < Bottom && o.Bottom > Top;
    public Box Union(Box o) => new(Math.Min(Left, o.Left), Math.Min(Top, o.Top), Math.Max(Right, o.Right), Math.Max(Bottom, o.Bottom));
    public Box Offset(double dx, double dy) => new(Left + dx, Top + dy, Right + dx, Bottom + dy);
}

/// <summary>Island placement rules (island spec §§ 2–4): which places exist, the drag zones and the
/// full-screen projection. Pure: callers pass what they measured.</summary>
public static class PlacementRules
{
    public static HostEnv Env(bool myDockFinder, bool finderBar) =>
        !myDockFinder ? HostEnv.Native : finderBar ? HostEnv.DockFinder : HostEnv.DockOnly;

    /// <summary>MyDockFinder present (E1 and E2): top, free, status bar; plain Windows (E3): top, free, status bar
    /// (the top edge's sides, no Finder bar under it) and the taskbar.</summary>
    public static IReadOnlyList<IslandPlacement> Available(HostEnv env) => env == HostEnv.Native
        ? [IslandPlacement.Top, IslandPlacement.Free, IslandPlacement.Finder, IslandPlacement.Tasker]
        : [IslandPlacement.Top, IslandPlacement.Free, IslandPlacement.Finder];

    /// <summary>A stored place made valid for the host: no taskbar place with MyDockFinder.</summary>
    public static IslandPlacement Canonical(IslandPlacement mode, HostEnv env) => mode switch
    {
        IslandPlacement.Tasker or IslandPlacement.Stick when env != HostEnv.Native => IslandPlacement.Free,
        _ => mode,
    };

    /// <summary>MyDockFinder's top band while dragging (§ 3.2), as on the Mac: below the band is free; in it, the pointer
    /// over where the centred top island hangs is the top island and anywhere else is the status bar.
    /// <paramref name="probeX"/> is the pointer.</summary>
    /// <param name="u">Pixels per design unit (the monitor's scale).</param>
    public static IslandPlacement TopBandZone(Box screen, Box? finderBar, double topIslandWidth, double probeX, double anchorTop,
        double releaseY, IslandPlacement current, double u)
    {
        var bandBottom = Math.Max(screen.Top + 28 * u, finderBar?.Bottom ?? double.MinValue);
        var slopY = current == IslandPlacement.Free ? 14 * u : 22 * u;
        var probeY = Math.Min(anchorTop, releaseY);
        if (probeY > bandBottom + slopY) return IslandPlacement.Free;
        return OverTop(probeX, screen, topIslandWidth, current, u) ? IslandPlacement.Top : IslandPlacement.Finder;
    }

    /// <summary>The top island has one place, the middle of the screen (macOS `MacIsland.zone`): the pointer over where it
    /// hangs, with some slack (more while it is already the top island, so it does not flick at the edge), keeps it there;
    /// anywhere else on the top edge is the status bar.</summary>
    public static bool OverTop(double pointerX, Box screen, double topIslandWidth, IslandPlacement current, double u) =>
        Math.Abs(pointerX - screen.CenterX) <= topIslandWidth / 2 + (current == IslandPlacement.Top ? 36 : 8) * u;

    /// <summary>Plain Windows while dragging (§ 3.3): near the top edge, only the middle is the top island and the
    /// sides are the status bar (as in MyDockFinder's band); touching the taskbar is the taskbar place; anywhere
    /// else free.</summary>
    public static IslandPlacement NativeZone(Box screen, Box? taskbar, Box island, double pointerX, double topIslandWidth, IslandPlacement current, double u)
    {
        var near = current is IslandPlacement.Top or IslandPlacement.Finder ? 36 : 18;
        var snap = Math.Clamp(near * u, 18 * u, 84 * u);
        if (island.Top <= screen.Top + snap)
        {
            return OverTop(pointerX, screen, topIslandWidth, current, u) ? IslandPlacement.Top : IslandPlacement.Finder;
        }
        if (taskbar is { } t)
        {
            var slop = current == IslandPlacement.Tasker ? 22 * u : 6 * u;
            if (island.Bottom >= t.Top - slop && island.Right > t.Left && island.Left < t.Right) return IslandPlacement.Tasker;
        }
        return IslandPlacement.Free;
    }

    /// <summary>Pulled down out of the status bar far enough, the island comes loose (§ 3.2.3).</summary>
    public static bool DetachesFromFinder(double deltaY, double u) => deltaY > Math.Max(22 * u, 18.0);

    /// <summary>Full-screen projection (§ 4.2): with the Finder bar the island goes to the status bar; on plain
    /// Windows to the taskbar; with MyDockFinder but no Finder bar it hides. Following a hidden bar hides it too.</summary>
    public static (IslandPlacement Mode, bool Hide, string Reason) Fullscreen(HostEnv env, bool ownerBarHidden, bool hideFollow) => env switch
    {
        HostEnv.DockFinder when ownerBarHidden && hideFollow => (IslandPlacement.Finder, true, "finder-hidden"),
        HostEnv.DockFinder => (IslandPlacement.Finder, false, ""),
        HostEnv.DockOnly => (IslandPlacement.Top, true, "dock-only"),
        _ when ownerBarHidden && hideFollow => (IslandPlacement.Tasker, true, "taskbar-hidden"),
        _ => (IslandPlacement.Tasker, false, ""),
    };
}

/// <summary>What the island was before another app went full screen, to come back to afterwards (§ 4.1).</summary>
public sealed record PlacementSnapshot(IslandPlacement Mode, double FreeX, double FreeY, double FinderRatio, double TaskbarRatio);

/// <summary>The full-screen state machine of § 4.1: a snapshot on entry, restored (made valid for the host as it
/// is then) on exit; a manual change while full screen drops the snapshot.</summary>
public sealed class FullscreenTracker
{
    private bool _was;
    public PlacementSnapshot? Saved { get; private set; }

    /// <summary>Returns the snapshot to restore when full screen just ended, else null.</summary>
    public PlacementSnapshot? Update(bool fullscreen, Func<PlacementSnapshot> capture)
    {
        PlacementSnapshot? restore = null;
        if (fullscreen && !_was) Saved = capture();
        else if (!fullscreen && _was) { restore = Saved; Saved = null; }
        _was = fullscreen;
        return restore;
    }

    public void ManualChange() => Saved = null;
}

/// <summary>Free spans of the taskbar between what occupies it (Start, pinned icons, the tray), for the
/// taskbar island to sit in (§ 3.3).</summary>
public static class TaskbarGaps
{
    public static List<(double Left, double Right)> Free(Box taskbar, IEnumerable<Box> occupied, double margin)
    {
        var blocks = occupied.Where(o => o.Right > taskbar.Left && o.Left < taskbar.Right)
            .Select(o => (L: Math.Max(taskbar.Left, o.Left - margin), R: Math.Min(taskbar.Right, o.Right + margin)))
            .OrderBy(b => b.L).ToList();
        var spans = new List<(double, double)>();
        var x = taskbar.Left + margin;
        foreach (var (l, r) in blocks)
        {
            if (l > x) spans.Add((x, l));
            x = Math.Max(x, r);
        }
        if (taskbar.Right - margin > x) spans.Add((x, taskbar.Right - margin));
        return spans;
    }

    /// <summary>The span the island fits: the one nearest the wanted centre that is wide enough, else the widest.</summary>
    public static (double Left, double Right)? Pick(IReadOnlyList<(double Left, double Right)> spans, double width, double wantedCenter)
    {
        if (spans.Count == 0) return null;
        var fit = spans.Where(s => s.Right - s.Left >= width).ToList();
        if (fit.Count == 0) return spans.MaxBy(s => s.Right - s.Left);
        return fit.MinBy(s => wantedCenter < s.Left ? s.Left - wantedCenter : wantedCenter > s.Right ? wantedCenter - s.Right : 0);
    }
}
