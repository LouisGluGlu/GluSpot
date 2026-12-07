using GluSpot.Core.Lyrics;
using GluSpot.Core.Net;
using GluSpot.Core.Settings;

namespace GluSpot.Core.Island;

/// <summary>What the desktop offers the island, in physical pixels of one monitor.</summary>
public sealed record IslandDesk
{
    /// <summary>The whole monitor.</summary>
    public Box Screen { get; init; }
    /// <summary>Physical pixels per DIP (1 at 100 %, 1.5 at 150 %).</summary>
    public double Scale { get; init; } = 1;
    public HostEnv Env { get; init; } = HostEnv.Native;
    /// <summary>MyFinder's bar (E1), or null.</summary>
    public Box? FinderBar { get; init; }
    /// <summary>The Windows taskbar at its resting place (E3), or null.</summary>
    public Box? Taskbar { get; init; }
    /// <summary>What occupies the taskbar (Start, icons, the tray).</summary>
    public IReadOnlyList<Box> TaskbarOccupied { get; init; } = [];

    /// <summary>The design unit: the old VISUAL_SCALE (0.75) times the monitor's scale.</summary>
    public double U => 0.75 * Scale;

    /// <summary>The status strip the finder place lives in: the real bar (E1), or E2's virtual strip at the
    /// top, 24–32 DIP tall.</summary>
    public Box StatusStrip => FinderBar ?? Box.At(Screen.Left, Screen.Top, Screen.Width, 28 * Scale);
}

/// <summary>The song's sizes, fixed for the whole song so lines never resize the island.</summary>
public readonly record struct IslandMeasure(double LyricWidth, double TitleWidth, bool Translated)
{
    public static IslandMeasure Default => new(258, 120, false);

    /// <summary>Mac's rule: the 60th percentile of the line widths (14 DIP bold), at least the title × 0.64,
    /// kept within 258…393 DIP.</summary>
    public static IslandMeasure Of(Song? song, LyricSheet lyrics, bool translated)
    {
        if (song is null) return Default;
        var widths = lyrics.Lines.Select(l => TextWidth(l.Text, 14)).Where(w => w > 0).OrderBy(w => w).ToList();
        var line = widths.Count == 0 ? 0 : widths[(int)Math.Round((widths.Count - 1) * 0.6)];
        var content = Math.Max(line, TextWidth(song.Title, 14) * 0.64);
        var lw = Math.Min(457.5 - 64.5, Math.Max(322.5 - 64.5, content));
        var title = Math.Max(TextWidth(song.Title, 13), TextWidth(song.Artist, 10) * 0.88);
        return new IslandMeasure(lw, title, translated && lyrics.Lines.Any(l => !string.IsNullOrEmpty(l.Translation)));
    }

    /// <summary>A close estimate of bold UI text width: CJK full width, Latin about 0.58 em, spaces 0.3 em.</summary>
    public static double TextWidth(string? text, double size)
    {
        if (string.IsNullOrEmpty(text)) return 0;
        double w = 0;
        foreach (var c in text)
            w += Chars.IsCjk(c) || c > 0x2E80 ? 1.0 : char.IsWhiteSpace(c) ? 0.3 : char.IsUpper(c) || char.IsDigit(c) ? 0.66 : 0.56;
        return w * size;
    }
}

/// <summary>The island's rectangles per place (after MacIsland.compactRect / openRect / barRect), in physical
/// pixels. The window is laid over exactly these.</summary>
public static class IslandGeometry
{
    /// <summary>Height of the free island, DIP (old 48 × 0.75).</summary>
    public const double FreeHeight = 36;
    /// <summary>Height of the hanging top island, DIP.</summary>
    public const double TopHeight = 30;
    /// <summary>Height of the expanded island, DIP.</summary>
    public const double OpenHeight = 132;

    public static double CompactWidthDip(IslandMeasure m) => 64.5 + m.LyricWidth;

    /// <summary>The bar island's width (cover, gap, the line), DIP, for a bar <paramref name="barHeightDip"/> tall.</summary>
    public static double BarWidthDip(IslandMeasure m, double barHeightDip) => 6 + (barHeightDip - 8) + 8 + Math.Min(m.LyricWidth, 300) + 6;

    public static Box Compact(IslandPlacement place, IslandDesk d, IslandMeasure m, IslandSettings s)
    {
        var k = d.Scale;
        var sc = d.Screen;
        var wide = CompactWidthDip(m) * k;
        switch (place)
        {
            case IslandPlacement.Top:
            {
                var h = (TopHeight + (m.Translated ? 15 : 0)) * k;
                // E1/E2: locked to the centre; plain Windows keeps where it was dropped along the edge.
                var cx = d.Env == HostEnv.Native && s.TopCenterRatio is { } r ? sc.Left + sc.Width * r : sc.CenterX;
                var x = Math.Clamp(cx - wide / 2, sc.Left, sc.Right - wide);
                return Box.At(x, sc.Top, wide, h);
            }
            case IslandPlacement.Finder:
            {
                var bar = d.StatusStrip;
                var h = bar.Height;
                var w = BarWidthDip(m, h / k) * k;
                return Box.At(ThirdsX(bar, s.FinderRatio, w), bar.Top, w, h);
            }
            case IslandPlacement.Tasker or IslandPlacement.Stick when d.Taskbar is { } t:
            {
                var h = Math.Max(24 * k, t.Height - 8 * k);
                var w = BarWidthDip(m, h / k) * k;
                var spans = TaskbarGaps.Free(t, d.TaskbarOccupied, 6 * k);
                var want = t.Left + t.Width * s.TaskbarRatio;
                var x = want - w / 2;
                if (TaskbarGaps.Pick(spans, w, want) is { } g)
                {
                    // Crowded: the pill narrows to the gap (cover only at the end).
                    w = Math.Min(w, g.Right - g.Left);
                    x = Math.Clamp(x, g.Left, g.Right - w);
                }
                return Box.At(x, t.Top + (t.Height - h) / 2, w, h);
            }
            default:
            {
                var h = FreeHeight * k;
                var x = s.FreeX ?? sc.CenterX - wide / 2;
                var top = s.FreeY ?? sc.Top + 80 * k;
                x = Math.Clamp(x, sc.Left + 4 * k, sc.Right - wide - 4 * k);
                top = Math.Clamp(top, sc.Top + 4 * k, sc.Bottom - h - 4 * k);
                return Box.At(x, top, wide, h);
            }
        }
    }

    /// <summary>Left, middle or right third of the bar: anchored at the near end, the centre or the far end.</summary>
    private static double ThirdsX(Box bar, double ratio, double w)
    {
        var at = bar.Left + bar.Width * ratio;
        var x = ratio < 1 / 3.0 ? at : ratio > 2 / 3.0 ? at - w : at - w / 2;
        return Math.Clamp(x, bar.Left + 8, bar.Right - w - 8);
    }

    /// <summary>The ratio that keeps a bar island where it is drawn, by the same thirds rule.</summary>
    public static double KeepRatio(Box bar, Box island)
    {
        var f = (island.CenterX - bar.Left) / Math.Max(1, bar.Width);
        var keep = f < 1 / 3.0 ? (island.Left - bar.Left) / bar.Width : f > 2 / 3.0 ? (island.Right - bar.Left) / bar.Width : f;
        return Math.Clamp(keep, 0, 1);
    }

    /// <summary>The expanded island: down from the top or the status bar, up from the taskbar, around the
    /// compact island when free.</summary>
    public static Box Open(IslandPlacement place, Box compact, IslandDesk d, IslandMeasure m)
    {
        var k = d.Scale;
        var sc = d.Screen;
        var w = Math.Min(705, Math.Max(352.5, (58 + 16 + 15 + 132 + 48) * 0.75 + Math.Max(m.TitleWidth, m.LyricWidth * 0.82))) * k;
        var h = OpenHeight * k;
        var x = Math.Clamp(compact.CenterX - w / 2, sc.Left + 6 * k, sc.Right - w - 6 * k);
        return place switch
        {
            IslandPlacement.Top => Box.At(x, sc.Top, w, h),
            IslandPlacement.Finder => Box.At(x, compact.Bottom + 4 * d.U, w, h),
            IslandPlacement.Tasker or IslandPlacement.Stick when d.Taskbar is { } t => Box.At(x, t.Top - 3 * k - h, w, h),
            _ => Box.At(x, Math.Clamp(compact.Top, sc.Top + 4 * k, sc.Bottom - h - 4 * k), w, h),
        };
    }

    /// <summary>Corner radii (top, bottom), DIP: square top on the top edge, capsule when free, a soft 6 in a bar.</summary>
    public static (double Top, double Bottom) Corners(IslandPlacement place, bool open, double heightDip) => place switch
    {
        IslandPlacement.Top => (0, open ? 30 * 0.75 : 12),
        IslandPlacement.Finder or IslandPlacement.Tasker or IslandPlacement.Stick => (open ? 30 * 0.75 : 6, open ? 30 * 0.75 : 6),
        _ => open ? (30 * 0.75, 30 * 0.75) : (heightDip / 2, heightDip / 2),
    };
}

/// <summary>The stored placement inputs the geometry reads.</summary>
public sealed record IslandSettings
{
    public double? FreeX { get; init; }
    public double? FreeY { get; init; }
    public double FinderRatio { get; init; } = 0.5;
    public double TaskbarRatio { get; init; } = 0.5;
    /// <summary>Plain Windows: where along the top edge the top island was dropped; null is the centre.</summary>
    public double? TopCenterRatio { get; init; }
}
