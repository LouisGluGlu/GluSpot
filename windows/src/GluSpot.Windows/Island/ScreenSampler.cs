using System.Runtime.InteropServices;
using GluSpot.Core.Island;
using static GluSpot.Windows.Island.Native;

namespace GluSpot.Windows.Island;

/// <summary>Reads the bar beside the island and the screen just outside it in one capture (island spec § 6.2),
/// for the transparency suggestion. Call it at most every 250–450 ms, never while drawing.</summary>
public static class ScreenSampler
{
    /// <param name="bar">The bar (taskbar or top strip), physical pixels.</param>
    /// <param name="island">The island's footprint in the bar, excluded with its neighbours sampled.</param>
    /// <param name="barAtTop">True for MyFinder / the top strip: the outside reference is below it.</param>
    public static BarMaterial? Sample(Box bar, Box island, bool barAtTop)
    {
        var spans = new List<(int L, int R)>();
        void Add(double l, double r)
        {
            var a = (int)Math.Max(bar.Left, l);
            var b = (int)Math.Min(bar.Right, r);
            if (b - a >= 8) spans.Add((a, b));
        }
        Add(island.Left - 28, island.Left - 4);
        Add(island.Right + 4, island.Right + 28);
        if (spans.Count == 0) return null;

        // One capture from just outside the bar to its middle.
        var top = (int)(barAtTop ? bar.Top : bar.Top - 8);
        var bottom = (int)(barAtTop ? bar.Bottom + 8 : bar.Bottom);
        var left = spans.Min(s => s.L);
        var right = spans.Max(s => s.R);
        var px = Grab(left, top, right - left, bottom - top);
        if (px is null) return null;
        var w = right - left;
        var midIn = (int)((bar.Top + bar.Bottom) / 2) - top;
        int[] inRows = [midIn - 2, midIn, midIn + 2];
        int[] outRows = barAtTop ? [bottom - top - 6, bottom - top - 4, bottom - top - 2] : [1, 3, 5];
        var inside = new List<byte>();
        var outside = new List<byte>();
        foreach (var (l, r) in spans)
            for (var x = l - left; x < r - left; x += 2)
                for (var k = 0; k < 3; k++)
                {
                    Pick(px, w, x, inRows[k], inside);
                    Pick(px, w, x, outRows[k], outside);
                }
        return MaterialClassifier.Classify(inside.ToArray(), outside.ToArray());
    }

    private static void Pick(byte[] bgra, int w, int x, int y, List<byte> to)
    {
        var i = (y * w + x) * 4;
        if (i < 0 || i + 2 >= bgra.Length) return;
        to.Add(bgra[i + 2]);
        to.Add(bgra[i + 1]);
        to.Add(bgra[i]);
    }

    /// <summary>Top-down BGRA pixels of a screen rectangle, or null.</summary>
    public static byte[]? Grab(int x, int y, int w, int h)
    {
        if (w <= 0 || h <= 0) return null;
        var screen = GetDC(0);
        var mem = CreateCompatibleDC(screen);
        var bi = new BITMAPINFOHEADER { biSize = Marshal.SizeOf<BITMAPINFOHEADER>(), biWidth = w, biHeight = -h, biPlanes = 1, biBitCount = 32 };
        var bmp = CreateDIBSection(mem, ref bi, 0, out var bits, 0, 0);
        try
        {
            if (bmp == 0) return null;
            var old = SelectObject(mem, bmp);
            var ok = BitBlt(mem, 0, 0, w, h, screen, x, y, SRCCOPY | CAPTUREBLT);
            SelectObject(mem, old);
            if (!ok) return null;
            var data = new byte[w * h * 4];
            Marshal.Copy(bits, data, 0, data.Length);
            return data;
        }
        finally
        {
            if (bmp != 0) DeleteObject(bmp);
            DeleteDC(mem);
            ReleaseDC(0, screen);
        }
    }
}
