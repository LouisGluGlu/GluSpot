using System.Diagnostics;
using GluSpot.Core.Island;
using static GluSpot.Windows.Island.Native;

namespace GluSpot.Windows.Island;

/// <summary>One look at the desktop around a monitor, in physical pixels.</summary>
public sealed record DeskState
{
    public required IslandDesk Desk { get; init; }
    public nint Monitor { get; init; }
    public bool MyDockFinder { get; init; }
    /// <summary>MyFinder's bar has slid away (auto-hide) or is cloaked.</summary>
    public bool FinderBarHidden { get; init; }
    /// <summary>The taskbar is auto-hidden right now (slid off or reduced to its wake strip).</summary>
    public bool TaskbarHidden { get; init; }
    /// <summary>The live bar rectangle while sliding, for 1:1 following.</summary>
    public Box? FinderBarLive { get; init; }
    public Box? TaskbarLive { get; init; }
    /// <summary>Another app is full screen on this monitor.</summary>
    public bool Fullscreen { get; init; }
}

/// <summary>Reads the desktop the island lives on (island spec § 2, § 5): MyDockFinder's process and its
/// MyFinderApp bar, the Windows taskbar with what occupies it and its auto-hide state, and the foreground
/// app's full screen. Evidence is live only: installed files never count.</summary>
public sealed class DesktopProbe
{
    private static readonly string[] DockProcesses = ["dock", "dock_64"];
    private static readonly HashSet<string> ShellClasses = ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd"];

    private DateTime _processCheckedAt = DateTime.MinValue;
    private bool _dock;
    private nint _finderHwnd;
    private Box? _finderResting;
    private nint _trayHwnd;

    /// <summary>The probe ignores our own windows when judging full screen.</summary>
    public int OwnProcessId { get; } = Environment.ProcessId;

    public DeskState Look(nint near)
    {
        var mon = MonitorFromWindow(near, MONITOR_DEFAULTTONEAREST);
        var mi = new MONITORINFO { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<MONITORINFO>() };
        GetMonitorInfo(mon, ref mi);
        var screen = ToBox(mi.rcMonitor);
        double scale = GetDpiForMonitor(mon, 0, out var dpi, out _) == 0 ? dpi / 96.0 : 1;

        // Processes are slow to list: every 3 s is enough to notice MyDockFinder starting or quitting.
        if (DateTime.UtcNow - _processCheckedAt > TimeSpan.FromSeconds(3))
        {
            _processCheckedAt = DateTime.UtcNow;
            _dock = DockProcesses.Any(n => { var p = Process.GetProcessesByName(n); var any = p.Length > 0; foreach (var x in p) x.Dispose(); return any; });
            if (!_dock) _finderHwnd = 0;
        }

        Box? finderLive = null;
        var finderHidden = false;
        if (_dock)
        {
            if (_finderHwnd == 0 || ClassOf(_finderHwnd) != "MyFinderApp") _finderHwnd = FindFinderBar(screen);
            if (_finderHwnd != 0 && GetWindowRect(_finderHwnd, out var fr))
            {
                var bar = ToBox(fr);
                if (NearMonitorTop(bar, screen))
                {
                    finderLive = bar;
                    var visibleH = Math.Min(bar.Bottom, screen.Bottom) - Math.Max(bar.Top, screen.Top);
                    finderHidden = !IsWindowVisible(_finderHwnd) || Cloaked(_finderHwnd) || visibleH <= Math.Max(4, bar.Height * 0.35);
                    if (!finderHidden && Math.Abs(bar.Top - screen.Top) <= 1) _finderResting = bar;
                }
                else _finderHwnd = 0;
            }
        }
        var finderBar = finderLive is null ? null : _finderResting ?? finderLive;

        Box? taskbarLive = null, taskbarRest = null;
        var taskbarHidden = false;
        var occupied = new List<Box>();
        if (!_dock)
        {
            var tray = _trayHwnd = FindTaskbar(mon);
            if (tray != 0 && GetWindowRect(tray, out var tr))
            {
                taskbarLive = ToBox(tr);
                var ab = new APPBARDATA { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<APPBARDATA>(), hWnd = tray };
                var auto = ((long)SHAppBarMessage(ABM_GETSTATE, ref ab) & ABS_AUTOHIDE) != 0;
                var t = taskbarLive.Value;
                var visible = Math.Min(t.Bottom, screen.Bottom) - Math.Max(t.Top, screen.Top);
                taskbarHidden = auto && (visible <= Math.Max(6 * 0.75 * scale, 4) || !IsWindowVisible(tray));
                // At rest the bar sits on the bottom edge, as tall as it is.
                taskbarRest = Box.At(screen.Left, screen.Bottom - t.Height, screen.Width, t.Height);
                occupied = Occupied(tray, taskbarRest.Value, t, scale);
            }
        }

        var desk = new IslandDesk
        {
            Screen = screen,
            Scale = scale,
            Env = PlacementRules.Env(_dock, finderBar is not null),
            FinderBar = finderBar,
            Taskbar = taskbarRest,
            TaskbarOccupied = occupied,
        };
        return new DeskState
        {
            Desk = desk,
            Monitor = mon,
            MyDockFinder = _dock,
            FinderBarHidden = finderHidden,
            FinderBarLive = finderLive,
            TaskbarHidden = taskbarHidden,
            TaskbarLive = taskbarLive,
            Fullscreen = ForegroundFullscreen(mon, screen),
        };
    }

    /// <summary>The bars' live rectangles from the cached windows, cheap enough for every frame (§ 5.1).</summary>
    public (Box? Finder, Box? Taskbar) Live()
    {
        Box? f = _finderHwnd != 0 && GetWindowRect(_finderHwnd, out var a) ? ToBox(a) : null;
        Box? t = _trayHwnd != 0 && GetWindowRect(_trayHwnd, out var b) ? ToBox(b) : null;
        return (f, t);
    }

    /// <summary>MyFinder's bar near this monitor's top; MyFinder hides it by sliding up, so it may sit just above.</summary>
    private static bool NearMonitorTop(Box bar, Box mon) =>
        bar.Right > mon.Left && bar.Left < mon.Right && bar.Width >= bar.Height && bar.Top <= mon.Top + bar.Height && bar.Bottom >= mon.Top - 1;

    private static nint FindFinderBar(Box screen)
    {
        nint found = 0;
        EnumWindows((h, _) =>
        {
            if (ClassOf(h) != "MyFinderApp" || !GetWindowRect(h, out var r) || !NearMonitorTop(ToBox(r), screen)) return true;
            found = h;
            return false;
        }, 0);
        return found;
    }

    private static nint FindTaskbar(nint mon)
    {
        var primary = FindWindow("Shell_TrayWnd", null);
        if (primary != 0 && MonitorFromWindow(primary, MONITOR_DEFAULTTONEAREST) == mon) return primary;
        nint found = 0;
        EnumWindows((h, _) =>
        {
            if (ClassOf(h) != "Shell_SecondaryTrayWnd" || MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST) != mon) return true;
            found = h;
            return false;
        }, 0);
        return found != 0 ? found : primary;
    }

    /// <summary>What occupies the bar (old select_windows_taskbar_occupied_rects): its child windows, less the
    /// task list itself, plus the task area (the icons), detected or estimated.</summary>
    private static List<Box> Occupied(nint tray, Box rest, Box live, double scale)
    {
        var u = 0.75 * scale;
        var dy = rest.Top - live.Top;
        var children = new List<(string Cls, Box R)>();
        EnumChildWindows(tray, (h, _) =>
        {
            if (IsWindowVisible(h) && GetWindowRect(h, out var r)) children.Add((ClassOf(h), ToBox(r).Offset(0, dy)));
            return true;
        }, 0);
        Box? task = null;
        foreach (var (cls, r) in children.Where(c => c.Cls is "MSTaskListWClass" or "MSTaskSwWClass").OrderBy(c => c.Cls == "MSTaskListWClass" ? 0 : 1))
        {
            var c = Clip(r, rest);
            if (c is { } k && k.Height >= rest.Height * 0.42 && k.Width >= 120 * u) { task = k; break; }
        }
        task ??= Fallback(rest, u);
        var list = new List<Box> { task.Value };
        foreach (var (cls, r) in children)
        {
            if (cls is "MSTaskListWClass" or "MSTaskSwWClass") continue;
            if (Clip(r, rest) is not { } c || c.Contains(task.Value.CenterX, task.Value.CenterY)) continue;
            if (c.Height < rest.Height * 0.28 || c.Width < 14 * u || c.Width > rest.Width * 0.9) continue;
            list.Add(c);
        }
        return list;
    }

    private static Box Fallback(Box t, double u)
    {
        var lead = Math.Min(Math.Max(56 * u, t.Height * 1.75), t.Width * 0.22);
        var trail = Math.Min(Math.Max(150 * u, t.Height * 4), t.Width * 0.32);
        var a = new Box(t.Left + lead, t.Top, t.Right - trail, t.Bottom);
        return a.Width >= 180 * u ? a : t;
    }

    private bool ForegroundFullscreen(nint mon, Box screen)
    {
        var fg = GetForegroundWindow();
        if (fg == 0 || ShellClasses.Contains(ClassOf(fg))) return false;
        GetWindowThreadProcessId(fg, out var pid);
        if (pid == OwnProcessId || MonitorFromWindow(fg, MONITOR_DEFAULTTONEAREST) != mon || !GetWindowRect(fg, out var r)) return false;
        var b = ToBox(r);
        return b.Left <= screen.Left && b.Top <= screen.Top && b.Right >= screen.Right && b.Bottom >= screen.Bottom;
    }

    private static Box? Clip(Box a, Box b)
    {
        var c = new Box(Math.Max(a.Left, b.Left), Math.Max(a.Top, b.Top), Math.Min(a.Right, b.Right), Math.Min(a.Bottom, b.Bottom));
        return c.Width > 0 && c.Height > 0 ? c : null;
    }

    internal static Box ToBox(RECT r) => new(r.Left, r.Top, r.Right, r.Bottom);
}
