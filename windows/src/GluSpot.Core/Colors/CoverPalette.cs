namespace GluSpot.Core.Colors;

/// <summary>The cover's main colours and their shares, as Android gets them from androidx Palette: 5 bits a
/// channel, boxes split at the median, with the default filter. A port of
/// <c>apple/GluSpot/Sea/CoverPalette.swift</c> (adapted from ColorCutQuantizer and Palette, Apache-2.0).
/// The caller scales the cover to about 112 × 112 without filtering first.</summary>
public static class CoverPalette
{
    /// <summary><paramref name="pixels"/> holds four bytes a pixel, RGBX, or BGRA when <paramref name="bgra"/> is set.</summary>
    public static List<Swatch> Swatches(ReadOnlySpan<byte> pixels, bool bgra = false, int maxColors = 16)
    {
        var count = new int[1 << 15];
        for (var i = 0; i + 3 < pixels.Length; i += 4)
        {
            int r = bgra ? pixels[i + 2] : pixels[i], g = pixels[i + 1], b = bgra ? pixels[i] : pixels[i + 2];
            count[(r >> 3) << 10 | (g >> 3) << 5 | (b >> 3)]++;
        }
        for (var c = 0; c < count.Length; c++) if (count[c] > 0 && Ignored(Parts(c))) count[c] = 0;
        var colors = Enumerable.Range(0, count.Length).Where(c => count[c] > 0).ToList();
        var found = colors.Count <= maxColors
            ? colors.Select(c => (C: Parts(c), N: count[c])).ToList()
            : Quantized(colors, count, maxColors);
        var total = (double)Math.Max(1, found.Sum(f => f.N));
        return found.Select(f => new Swatch(ColorOf(f.C), f.N / total)).ToList();
    }

    private sealed record Box(int Lo, int Hi, int Volume, int Population, int Longest)
    {
        public int Count => Hi - Lo + 1;
    }

    private static List<(int[] C, int N)> Quantized(List<int> distinct, int[] count, int maxColors)
    {
        var colors = distinct.ToArray();
        Box MakeBox(int lo, int hi)
        {
            int[] min = [31, 31, 31], max = [0, 0, 0];
            var population = 0;
            for (var k = lo; k <= hi; k++)
            {
                population += count[colors[k]];
                var p = Parts(colors[k]);
                for (var j = 0; j < 3; j++) { min[j] = Math.Min(min[j], p[j]); max[j] = Math.Max(max[j], p[j]); }
            }
            int[] side = [max[0] - min[0], max[1] - min[1], max[2] - min[2]];
            var longest = side[0] >= side[1] && side[0] >= side[2] ? 0 : side[1] >= side[2] ? 1 : 2;
            return new Box(lo, hi, (side[0] + 1) * (side[1] + 1) * (side[2] + 1), population, longest);
        }
        var boxes = new List<Box> { MakeBox(0, colors.Length - 1) };
        // The largest box is split until there are enough.
        while (boxes.Count < maxColors)
        {
            var i = 0;
            for (var k = 1; k < boxes.Count; k++) if (boxes[k].Volume > boxes[i].Volume) i = k;
            var b = boxes[i];
            if (b.Count <= 1) break;
            boxes.RemoveAt(i);
            int[] order = new[] { new[] { 0, 1, 2 }, new[] { 1, 0, 2 }, new[] { 2, 1, 0 } }[b.Longest];
            int Key(int c) { var p = Parts(c); return p[order[0]] << 10 | p[order[1]] << 5 | p[order[2]]; }
            Array.Sort(colors, b.Lo, b.Count, Comparer<int>.Create((x, y) => Key(x).CompareTo(Key(y))));
            int split = b.Lo, seen = 0;
            for (var k = b.Lo; k <= b.Hi; k++)
            {
                seen += count[colors[k]];
                if (seen >= b.Population / 2) { split = Math.Min(b.Hi - 1, k); break; }
            }
            boxes.Add(MakeBox(split + 1, b.Hi));
            boxes.Add(MakeBox(b.Lo, split));
        }
        var output = new List<(int[], int)>();
        foreach (var b in boxes)
        {
            var sum = new long[3];
            for (var k = b.Lo; k <= b.Hi; k++)
            {
                var p = Parts(colors[k]);
                for (var j = 0; j < 3; j++) sum[j] += (long)p[j] * count[colors[k]];
            }
            var mean = sum.Select(s => (int)Math.Floor((double)s / b.Population + 0.5)).ToArray();
            if (!Ignored(mean)) output.Add((mean, b.Population));
        }
        return output;
    }

    private static int[] Parts(int c) => [c >> 10, c >> 5 & 31, c & 31];
    private static Rgb ColorOf(int[] p) => new((p[0] << 3) / 255.0, (p[1] << 3) / 255.0, (p[2] << 3) / 255.0);

    /// <summary>Palette's default filter: near black, near white, or near the red side of the I line.</summary>
    private static bool Ignored(int[] p)
    {
        var c = ColorOf(p);
        var l = c.Lightness;
        if (l <= 0.05 || l >= 0.95) return true;
        var saturation = (c.Value - Math.Min(c.R, Math.Min(c.G, c.B))) / (1 - Math.Abs(2 * l - 1));
        return c.Hue >= 10 && c.Hue <= 37 && saturation <= 0.82;
    }
}
